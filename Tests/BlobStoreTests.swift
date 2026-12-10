import Foundation
import Testing

@Suite("BlobStore")
struct BlobStoreTests {

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClipbaraBlobTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("Saves, loads, and deletes offloaded blobs atomically")
    func saveLoadDeleteRoundTrip() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let id = UUID()
        let payload = Data(repeating: 0xAB, count: BlobStore.offloadThreshold + 1024)

        let fileName = try #require(BlobStore.save(payload, id: id, in: dir))
        #expect(fileName == "\(id.uuidString).blob")
        #expect(BlobStore.load(fileName: fileName, in: dir) == payload)

        BlobStore.delete(fileName: fileName, in: dir)
        #expect(BlobStore.load(fileName: fileName, in: dir) == nil)
    }

    @Test("Prunes orphaned blobs while keeping active references")
    func prunesOnlyOrphans() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let activeID = UUID()
        let orphanID = UUID()
        let activeFile = try #require(BlobStore.save(Data([1, 2, 3]), id: activeID, in: dir))
        let orphanFile = try #require(BlobStore.save(Data([4, 5, 6]), id: orphanID, in: dir))

        let removed = BlobStore.pruneOrphans(keeping: [activeFile], in: dir)
        #expect(removed == 1)
        #expect(BlobStore.load(fileName: activeFile, in: dir) == Data([1, 2, 3]))
        #expect(BlobStore.load(fileName: orphanFile, in: dir) == nil)
    }
}
