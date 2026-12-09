import Foundation

/// A screenshot ready to upload, already compressed.
public struct Attachment: Sendable, Equatable, Identifiable {
    public let id: UUID
    /// The compressed JPEG bytes.
    public let data: Data
    public let contentType: String
    /// Thumbnail, used only for the form's preview.
    public let thumbnail: Data?

    public var byteCount: Int { data.count }

    init(id: UUID = UUID(), data: Data, contentType: String, thumbnail: Data?) {
        self.id = id
        self.data = data
        self.contentType = contentType
        self.thumbnail = thumbnail
    }

    /// Compresses an image down to something worth uploading.
    ///
    /// Screenshots picked from the library are routinely several megabytes — slow to
    /// send and liable to hit the server's 5 MB cap. Downscaling the long edge to
    /// `maxDimension` and re-encoding as JPEG puts a typical iPhone screenshot at
    /// 200–400 KB.
    public static func make(
        from image: PlatformImage,
        maxDimension: CGFloat = 1600,
        quality: CGFloat = 0.7
    ) throws -> Attachment {
        let resized = image.rater_resized(maxDimension: maxDimension)
        guard let data = resized.rater_jpegData(quality: quality) else {
            throw RaterError.attachmentEncodingFailed
        }
        let thumb = image.rater_resized(maxDimension: 240).rater_jpegData(quality: 0.6)
        return Attachment(data: data, contentType: "image/jpeg", thumbnail: thumb)
    }

    /// Builds one from the raw data the photo picker hands back.
    public static func make(
        fromImageData imageData: Data,
        maxDimension: CGFloat = 1600,
        quality: CGFloat = 0.7
    ) throws -> Attachment {
        guard let image = PlatformImage(data: imageData) else {
            throw RaterError.attachmentEncodingFailed
        }
        return try make(from: image, maxDimension: maxDimension, quality: quality)
    }
}
