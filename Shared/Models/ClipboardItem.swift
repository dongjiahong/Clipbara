import Foundation
import SwiftData

@Model
final class ClipboardItem {

    var id: UUID
    var contentTypeRaw: String
    @Attribute(.externalStorage) var rawData: Data
    var textContent: String?
    @Attribute(.externalStorage) var thumbnailData: Data?
    var sourceAppName: String?
    var sourceAppBundleId: String?
    var contentHash: String
    var copiedAt: Date
    var userTitle: String?
    var isPinned: Bool
    /// File name inside `BlobStore` when large payloads are offloaded to disk.
    var blobFileName: String?
    /// Cached byte count of the full payload so card footers never fault blobs into RAM.
    var rawDataByteCount: Int?

    var contentType: ContentType {
        get { ContentType(rawValue: contentTypeRaw) ?? .unknown }
        set { contentTypeRaw = newValue.rawValue }
    }

    /// Loads the full payload on demand, reading from `BlobStore` when offloaded.
    var resolvedRawData: Data {
        if let blobFileName, let offloaded = BlobStore.load(fileName: blobFileName) {
            return offloaded
        }
        return rawData
    }

    /// Byte count of the payload without faulting offloaded blobs from disk.
    var displayByteCount: Int {
        if let rawDataByteCount {
            return rawDataByteCount
        }
        return rawData.count
    }

    init(
        contentType: ContentType,
        rawData: Data,
        textContent: String? = nil,
        thumbnailData: Data? = nil,
        sourceAppName: String? = nil,
        sourceAppBundleId: String? = nil,
        contentHash: String,
        blobFileName: String? = nil,
        rawDataByteCount: Int? = nil
    ) {
        self.id = UUID()
        self.contentTypeRaw = contentType.rawValue
        self.rawData = rawData
        self.textContent = textContent
        self.thumbnailData = thumbnailData
        self.sourceAppName = sourceAppName
        self.sourceAppBundleId = sourceAppBundleId
        self.contentHash = contentHash
        self.copiedAt = Date()
        self.isPinned = false
        self.blobFileName = blobFileName
        self.rawDataByteCount = rawDataByteCount ?? rawData.count
    }
}
