import Foundation
import Combine

/// Mirror and announcement-page configuration, persisted to UserDefaults.
///
/// Ported from the AO3Mirror standalone app (`Models.swift`). Keys are namespaced under
/// `yd_ao3_` so they do not collide with the former standalone app's defaults.
@MainActor
final class MirrorStore: ObservableObject {
    @Published var mirrors: [Ao3Mirror] = []
    @Published var sources: [MirrorSource] = []
    @Published var lastGoodMirrorId: String?

    private let mirrorsKey = "yd_ao3_mirrors.v1"
    private let sourcesKey = "yd_ao3_mirrorSources.v1"
    private let lastGoodKey = "yd_ao3_lastGoodMirrorId.v1"

    init() {
        load()
        if mirrors.isEmpty {
            seedDefaults()
        }
        if sources.isEmpty {
            seedSources()
        }
        save()
    }

    func load() {
        if let data = UserDefaults.standard.data(forKey: mirrorsKey),
           let decoded = try? JSONDecoder().decode([Ao3Mirror].self, from: data) {
            mirrors = decoded
        }
        if let data = UserDefaults.standard.data(forKey: sourcesKey),
           let decoded = try? JSONDecoder().decode([MirrorSource].self, from: data) {
            sources = decoded
        }
        lastGoodMirrorId = UserDefaults.standard.string(forKey: lastGoodKey)
    }

    func save() {
        if let data = try? JSONEncoder().encode(mirrors) {
            UserDefaults.standard.set(data, forKey: mirrorsKey)
        }
        if let data = try? JSONEncoder().encode(sources) {
            UserDefaults.standard.set(data, forKey: sourcesKey)
        }
        if let lastGoodMirrorId {
            UserDefaults.standard.set(lastGoodMirrorId, forKey: lastGoodKey)
        } else {
            UserDefaults.standard.removeObject(forKey: lastGoodKey)
        }
    }

    func addSource(_ source: MirrorSource) {
        sources.append(source)
        save()
    }

    func deleteSource(_ source: MirrorSource) {
        sources.removeAll { $0.id == source.id }
        save()
    }

    func add(_ mirror: Ao3Mirror) {
        mirrors.append(mirror)
        save()
    }

    func update(_ mirror: Ao3Mirror) {
        if let i = mirrors.firstIndex(where: { $0.id == mirror.id }) {
            mirrors[i] = mirror
            save()
        }
    }

    func delete(_ mirror: Ao3Mirror) {
        mirrors.removeAll { $0.id == mirror.id }
        save()
    }

    /// Normalized hosts already in the list, for the announcement-page extractor to dedupe.
    var existingHosts: Set<String> {
        Set(mirrors.compactMap { MirrorSourceFetcher.host(of: $0.baseUrl) })
    }

    /// Backup/restore: replace the whole mirror list.
    func replace(_ list: [Ao3Mirror]) {
        mirrors = list
        save()
    }

    func toggle(_ mirror: Ao3Mirror) {
        var m = mirror
        m.enabled.toggle()
        update(m)
    }

    private func seedDefaults() {
        mirrors = [
            Ao3Mirror.make(name: "notfun", baseUrl: "https://notfun.one/"),
            Ao3Mirror.make(name: "nlzq", baseUrl: "https://nlzq.one/"),
            Ao3Mirror.make(name: "ao3-cn", baseUrl: "https://www.ao3-cn.com/"),
            Ao3Mirror.make(name: "aoya.moe", baseUrl: "https://aoya.moe/"),
            Ao3Mirror.make(name: "mera.moe", baseUrl: "https://mera.moe/"),
            Ao3Mirror.make(name: "go3-cn.online", baseUrl: "https://go3-cn.online/"),
            Ao3Mirror.make(name: "go3-cn.blog", baseUrl: "https://go3-cn.blog/"),
            Ao3Mirror.make(name: "go3-cn.xyz", baseUrl: "https://go3-cn.xyz/"),
            Ao3Mirror.make(name: "cn.ao33.site", baseUrl: "https://cn.ao33.site/"),
            Ao3Mirror.make(name: "a.ao3mirror.top", baseUrl: "https://a.ao3mirror.top/"),
            Ao3Mirror.make(name: "10wen", baseUrl: "https://www.10wen.eu/", note: "拾文下载，安卓直连源站")
        ]
    }

    private func seedSources() {
        sources = [
            MirrorSource.make(url: "https://yamo.me/", note: "AO3 镜像发布页")
        ]
    }
}
