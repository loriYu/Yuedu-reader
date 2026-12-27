import Foundation

/// 解析 WebDAV PROPFIND (Depth=1) 返回的 multistatus XML，抽取文件条目的 href 与大小。
/// 命名空间前缀不固定，按元素本地名匹配。
enum WebDAVListingParser {

    static func parse(data: Data, basePath: String) -> [WebDADRemoteEntry] {
        let delegate = ParserDelegate(basePath: basePath)
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.entries
    }

    private final class ParserDelegate: NSObject, XMLParserDelegate {
        let basePath: String
        var entries: [WebDADRemoteEntry] = []

        private var currentHref: String?
        private var currentSize: Int64?
        private var inHref = false
        private var inSize = false
        private var hrefBuffer = ""
        private var sizeBuffer = ""

        init(basePath: String) {
            self.basePath = basePath
        }

        func parser(_ parser: XMLParser, didStartElement elementName: String,
                    namespaceURI: String?, qualifiedName qName: String?,
                    attributes attributeDict: [String: String]) {
            let local = elementName.localNameAfterNamespace
            if local == "href" {
                inHref = true; hrefBuffer = ""
            } else if local == "getcontentlength" {
                inSize = true; sizeBuffer = ""
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if inHref { hrefBuffer += string }
            if inSize { sizeBuffer += string }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String,
                    namespaceURI: String?, qualifiedName qName: String?) {
            let local = elementName.localNameAfterNamespace
            if local == "href" {
                inHref = false
                currentHref = hrefBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
            } else if local == "getcontentlength" {
                inSize = false
                currentSize = Int64(sizeBuffer.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
            } else if local == "response" {
                if let href = currentHref,
                   let relative = WebDAVListingParser.relativePath(href: href, basePath: basePath),
                   !relative.isEmpty {
                    entries.append(WebDADRemoteEntry(relativePath: relative, size: currentSize ?? 0))
                }
                currentHref = nil; currentSize = nil
            }
        }
    }

    /// 把绝对/编码 href 转成相对 basePath 的路径；目录条目（结尾 "/"）返回 nil。
    fileprivate static func relativePath(href: String, basePath: String) -> String? {
        if href.hasSuffix("/") { return nil }
        guard let decoded = href.removingPercentEncoding else { return nil }
        let base = basePath.hasSuffix("/") ? basePath : basePath + "/"
        if decoded == base.dropLast() || decoded.isEmpty { return nil }
        if decoded.hasPrefix(base) {
            return String(decoded.dropFirst(base.count))
        }
        // href 不带 base 前缀时，取最后一段。
        return decoded.components(separatedBy: "/").last
    }
}

private extension String {
    /// 去掉命名空间前缀，取本地元素名。
    var localNameAfterNamespace: String {
        components(separatedBy: ":").last ?? self
    }
}
