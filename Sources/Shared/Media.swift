// Fresco — node media folder: safe file names, manifest of verified files.
import Foundation

enum MediaName {
    static let allowedExtensions: Set<String> = ["mov", "mp4", "m4v"]

    /// Accepts only plain file names: letters, digits, dot, dash, underscore; a video extension; no paths.
    static func sanitize(_ name: String) -> String? {
        guard !name.isEmpty, name.count <= 128, !name.hasPrefix(".") else { return nil }
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        guard name.allSatisfy({ allowed.contains($0) }), !name.contains("..") else { return nil }
        let ext = (name as NSString).pathExtension.lowercased()
        guard allowedExtensions.contains(ext) else { return nil }
        return name
    }
}

/// Files in ~/Movies/Fresco. A file counts only after its SHA-256 was checked on arrival.
final class MediaLibrary {
    let folder: URL
    private let incoming: URL
    private let manifestURL: URL
    private let state = Locked<[String: MediaItem]>([:])

    init(folder: URL? = nil) {
        let base = folder ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Movies", isDirectory: true)
            .appendingPathComponent("Fresco", isDirectory: true)
        self.folder = base
        incoming = base.appendingPathComponent(".incoming", isDirectory: true)
        manifestURL = base.appendingPathComponent(".manifest.json")
        try? FileManager.default.createDirectory(at: incoming, withIntermediateDirectories: true)
        load()
        cleanIncoming()
    }

    var items: [MediaItem] { state.get().values.sorted { $0.name < $1.name } }

    func item(named name: String) -> MediaItem? { state.get()[name] }

    func url(for name: String) -> URL { folder.appendingPathComponent(name) }

    func incomingURL(for name: String) -> URL { incoming.appendingPathComponent(name + ".part") }

    var freeSpace: Int64 { FileInfo.freeSpace(at: folder) }

    /// Moves a verified file into place and records it.
    func commit(partURL: URL, name: String, hash: String, size: Int64) throws {
        let dest = url(for: name)
        if FileManager.default.fileExists(atPath: dest.path) {
            _ = try FileManager.default.replaceItemAt(dest, withItemAt: partURL)
        } else {
            try FileManager.default.moveItem(at: partURL, to: dest)
        }
        state.update { $0[name] = MediaItem(name: name, hash: hash, size: size) }
        save()
    }

    func remove(_ name: String) {
        guard MediaName.sanitize(name) != nil else { return }
        try? FileManager.default.removeItem(at: url(for: name))
        state.update { $0[name] = nil }
        save()
    }

    /// Re-reads the manifest and drops entries whose file is gone or has a different size.
    private func load() {
        guard let data = try? Data(contentsOf: manifestURL), let list = JSON.decode([MediaItem].self, data) else { return }
        var map: [String: MediaItem] = [:]
        for item in list where MediaName.sanitize(item.name) != nil {
            if FileInfo.size(url(for: item.name)) == item.size { map[item.name] = item }
        }
        state.set(map)
    }

    private func save() {
        guard let data = JSON.encode(items) else { return }
        try? data.write(to: manifestURL, options: .atomic)
    }

    private func cleanIncoming() {
        let leftovers = (try? FileManager.default.contentsOfDirectory(at: incoming, includingPropertiesForKeys: nil)) ?? []
        for url in leftovers { try? FileManager.default.removeItem(at: url) }
    }
}
