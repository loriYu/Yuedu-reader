import Foundation

/// 远端目录里的一个条目：相对正文根目录的路径与字节数。
struct WebDADRemoteEntry: Equatable {
    let relativePath: String
    let size: Int64
}

/// 一台 WebDAV 服务器的无状态传输客户端。
///
/// 与现有 `WebDAVManager` 的传输口径对齐（专用会话、Basic 鉴权、瞬断重试一次），
/// 但不绑定某一组账号：第二台「正文网盘」用它连接，避免改动已通过的主备份链路。
struct WebDAVDriveClient {
    let serverUrl: String
    let username: String
    let password: String

    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.waitsForConnectivity = true
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 300
        config.httpShouldUsePipelining = false
        return URLSession.trusting(config)
    }()

    // MARK: - Transport

    private func makeRequest(path: String) throws -> URLRequest {
        let base = serverUrl.hasSuffix("/") ? String(serverUrl.dropLast()) : serverUrl
        guard !base.isEmpty, let url = URL(string: base + path) else {
            throw WebDAVError.invalidURL
        }
        var request = URLRequest(url: url, timeoutInterval: 30)
        let credentials = "\(username):\(password)"
        let encoded = Data(credentials.utf8).base64EncodedString()
        request.setValue("Basic \(encoded)", forHTTPHeaderField: "Authorization")
        return request
    }

    private func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await Self.session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw WebDAVError.noData }
            return (data, http)
        } catch {
            guard let urlError = error as? URLError,
                  urlError.code == .networkConnectionLost || urlError.code == .timedOut else {
                throw error
            }
            AppLogger.sync("drive WebDAV retry after transient \(urlError.code.rawValue)", level: .notice)
            let (data, response) = try await Self.session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw WebDAVError.noData }
            return (data, http)
        }
    }

    // MARK: - Actions

    func testConnection() async -> Bool {
        do {
            var request = try makeRequest(path: "/")
            request.httpMethod = "PROPFIND"
            request.setValue("0", forHTTPHeaderField: "Depth")
            let (_, http) = try await send(request)
            return http.statusCode == 200 || http.statusCode == 207
        } catch {
            return false
        }
    }

    func mkcol(path: String) async throws {
        var request = try makeRequest(path: path)
        request.httpMethod = "MKCOL"
        let (_, http) = try await send(request)
        guard http.statusCode == 201 || http.statusCode == 405 || http.statusCode == 200 else {
            throw WebDAVError.connectionFailed(http.statusCode)
        }
    }

    func put(data: Data, path: String) async throws {
        var request = try makeRequest(path: path)
        request.httpMethod = "PUT"
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.httpBody = data
        let (_, http) = try await send(request)
        AppLogger.sync("drive PUT \(path) \(data.count)B → \(http.statusCode)", level: .notice)
        if http.statusCode == 401 { throw WebDAVError.authenticationFailed }
        if !(200...299).contains(http.statusCode) { throw WebDAVError.connectionFailed(http.statusCode) }
    }

    /// 列举 `path` 目录下的文件条目（Depth=1），返回相对该目录的路径。目录本身与子目录剔除。
    func listEntries(path: String) async throws -> [WebDADRemoteEntry] {
        var request = try makeRequest(path: path)
        request.httpMethod = "PROPFIND"
        request.setValue("1", forHTTPHeaderField: "Depth")
        request.setValue("application/xml", forHTTPHeaderField: "Content-Type")
        let (data, http) = try await send(request)
        if http.statusCode == 404 { return [] }
        if http.statusCode == 401 { throw WebDAVError.authenticationFailed }
        guard http.statusCode == 200 || http.statusCode == 207 else {
            throw WebDAVError.connectionFailed(http.statusCode)
        }
        return WebDAVListingParser.parse(data: data, basePath: path)
    }
}
