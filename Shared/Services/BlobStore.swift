import Foundation

/// Disk-backed storage for large clipboard payloads (`>= offloadThreshold`).
///
/// Storing big images and rich payloads outside SwiftData keeps SQLite lean,
/// prevents full-blob faulting when rendering card lists, and protects against
/// memory spikes (OOM) during scrolling or search.
enum BlobStore {
    /// Payloads at or above 64 KB are offloaded to individual files on disk.
    static let offloadThreshold = 64 * 1024

    private static let directoryName = "com.minsang.PasteClip"
    private static let blobsFolderName = "Blobs"

    static var defaultDirectory: URL {
        let fm = FileManager.default
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.temporaryDirectory
        return appSupport
            .appendingPathComponent(directoryName, isDirectory: true)
            .appendingPathComponent(blobsFolderName, isDirectory: true)
    }

    /// Writes `data` atomically to `<directory>/<id>.blob` and returns the file name.
    @discardableResult
    static func save(_ data: Data, id: UUID, in directory: URL? = nil) -> String? {
        let dir = directory ?? defaultDirectory
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let fileName = "\(id.uuidString).blob"
            let url = dir.appendingPathComponent(fileName)
            try data.write(to: url, options: .atomic)
            return fileName
        } catch {
            return nil
        }
    }

    /// Reads the offloaded blob for `fileName`, returning nil if missing or unreadable.
    static func load(fileName: String, in directory: URL? = nil) -> Data? {
        let dir = directory ?? defaultDirectory
        let url = dir.appendingPathComponent(fileName)
        return try? Data(contentsOf: url, options: .mappedIfSafe)
    }

    /// Deletes a single blob file if `fileName` is non-nil.
    static func delete(fileName: String?, in directory: URL? = nil) {
        guard let fileName, !fileName.isEmpty else { return }
        let dir = directory ?? defaultDirectory
        let url = dir.appendingPathComponent(fileName)
        try? FileManager.default.removeItem(at: url)
    }

    /// Removes blob files on disk that are no longer referenced by any active clip
    /// or undo record. Returns the number of orphaned files removed.
    @discardableResult
    static func pruneOrphans(keeping activeFileNames: Set<String>, in directory: URL? = nil) -> Int {
        let dir = directory ?? defaultDirectory
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(atPath: dir.path) else { return 0 }
        var removed = 0
        for file in files where file.hasSuffix(".blob") && !activeFileNames.contains(file) {
            let url = dir.appendingPathComponent(file)
            if (try? fm.removeItem(at: url)) != nil {
                removed += 1
            }
        }
        return removed
    }
}
