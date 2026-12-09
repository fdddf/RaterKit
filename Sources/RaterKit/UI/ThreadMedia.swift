import PhotosUI
import SwiftUI

// MARK: - Links

/// Message text with its web addresses, emails and phone numbers made tappable.
///
/// Detection runs on the device rather than trusting markup in the message, so neither
/// side can dress a link up as something else: what is shown is what opens.
struct LinkedText: View {
    let text: String
    /// Links on the accent-colored bubble are drawn in the bubble's text color, underlined,
    /// so they stay visible against the accent.
    let linkColor: Color

    var body: some View {
        Text(Self.attributed(text))
            .tint(linkColor)
    }

    /// Pure, so callable off the main actor — a View's statics are main-actor by default.
    nonisolated static func attributed(_ text: String) -> AttributedString {
        var attributed = AttributedString(text)
        guard let detector else { return attributed }

        let range = NSRange(text.startIndex..., in: text)
        for match in detector.matches(in: text, range: range) {
            guard let url = match.url ?? match.phoneNumber.flatMap({ URL(string: "tel:\($0.filter { !$0.isWhitespace })") }),
                  let textRange = Range(match.range, in: text),
                  let lower = AttributedString.Index(textRange.lowerBound, within: attributed),
                  let upper = AttributedString.Index(textRange.upperBound, within: attributed)
            else { continue }
            // http, https, mailto and tel only: a `javascript:` or app-scheme link in a
            // message has no business being one tap away.
            guard let scheme = url.scheme?.lowercased(),
                  ["http", "https", "mailto", "tel"].contains(scheme)
            else { continue }
            attributed[lower..<upper].link = url
            attributed[lower..<upper].underlineStyle = .single
        }
        return attributed
    }

    /// NSDataDetector is immutable once built and documented as safe to share across threads.
    nonisolated(unsafe) private static let detector = try? NSDataDetector(
        types: NSTextCheckingResult.CheckingType.link.rawValue
            | NSTextCheckingResult.CheckingType.phoneNumber.rawValue
    )
}

// MARK: - Pictures in bubbles

/// Where a picture's pixels come from: the server, or the device for a message still
/// on its way.
enum ThreadImageSource: Identifiable, Equatable {
    case remote(ThreadAttachment)
    case local(id: String, data: Data)

    var id: String {
        switch self {
        case .remote(let attachment): attachment.id
        case .local(let id, _): id
        }
    }
}

/// One to four pictures, sized like a chat app shows them: a lone picture at its own
/// aspect ratio, several as a grid of squares.
struct ThreadImageGrid: View {
    let sources: [ThreadImageSource]
    let load: (ThreadAttachment) async throws -> Data
    let onOpen: (PlatformImage) -> Void

    private let single = CGSize(width: 220, height: 260)
    private let tile: CGFloat = 108

    var body: some View {
        if sources.count == 1, let source = sources.first {
            ThreadImageTile(source: source, load: load, onOpen: onOpen, fit: true)
                .frame(maxWidth: single.width, maxHeight: single.height)
        } else {
            LazyVGrid(columns: [GridItem(.fixed(tile), spacing: 4), GridItem(.fixed(tile), spacing: 4)],
                      spacing: 4) {
                ForEach(sources) { source in
                    ThreadImageTile(source: source, load: load, onOpen: onOpen, fit: false)
                        .frame(width: tile, height: tile)
                        .clipped()
                }
            }
            .fixedSize()
        }
    }
}

private struct ThreadImageTile: View {
    let source: ThreadImageSource
    let load: (ThreadAttachment) async throws -> Data
    let onOpen: (PlatformImage) -> Void
    /// A lone picture keeps its aspect ratio; grid tiles are filled squares.
    let fit: Bool

    @State private var image: PlatformImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                Button {
                    onOpen(image)
                } label: {
                    if fit {
                        Image(platformImage: image).resizable().scaledToFit()
                    } else {
                        Image(platformImage: image).resizable().scaledToFill()
                            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("rater.thread.photo", bundle: .module))
            } else {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.raterSecondaryFill)
                    .frame(width: fit ? 160 : nil, height: fit ? 160 : nil)
                    .overlay {
                        if failed {
                            Button {
                                failed = false
                                Task { await fetch() }
                            } label: {
                                Image(systemName: "arrow.clockwise")
                                    .foregroundStyle(.secondary)
                            }
                            .accessibilityLabel(Text("rater.conversations.retry", bundle: .module))
                        } else {
                            ProgressView()
                        }
                    }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .task(id: source.id) { await fetch() }
    }

    private func fetch() async {
        guard image == nil else { return }
        do {
            let data: Data
            switch source {
            case .remote(let attachment): data = try await load(attachment)
            case .local(_, let bytes): data = bytes
            }
            // Decoding a full-size JPEG is worth keeping off the main thread while
            // the transcript scrolls.
            let decoded = await Task.detached(priority: .userInitiated) {
                PlatformImage(data: data)?.rater_preparedForDisplay()
            }.value
            if let decoded { image = decoded } else { failed = true }
        } catch is CancellationError {
            // The row scrolled away; it fetches again when it comes back.
        } catch {
            failed = true
        }
    }
}

// MARK: - Full screen

/// A picture someone tapped, for the full-screen viewer.
struct ViewedImage: Identifiable {
    let id = UUID()
    let image: PlatformImage
}

/// One picture on black: pinch or double-tap to zoom, share it, swipe the close button.
struct ThreadImageViewer: View {
    let image: PlatformImage
    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1
    @State private var settledScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var settledOffset: CGSize = .zero

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()

            Image(platformImage: image)
                .resizable()
                .scaledToFit()
                .scaleEffect(scale)
                .offset(offset)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ignoresSafeArea()
                .gesture(
                    MagnifyGesture()
                        .onChanged { scale = max(1, settledScale * $0.magnification) }
                        .onEnded { _ in
                            settledScale = scale
                            if scale == 1 { resetPan() }
                        }
                        .simultaneously(with: DragGesture()
                            .onChanged { value in
                                guard scale > 1 else { return }
                                offset = CGSize(width: settledOffset.width + value.translation.width,
                                                height: settledOffset.height + value.translation.height)
                            }
                            .onEnded { value in
                                if scale > 1 {
                                    settledOffset = offset
                                } else if value.translation.height > 120 {
                                    // Pulling an unzoomed picture down puts it away.
                                    dismiss()
                                }
                            })
                )
                .onTapGesture(count: 2) {
                    withAnimation(.spring(duration: 0.3)) {
                        scale = scale > 1 ? 1 : 2.5
                        settledScale = scale
                        if scale == 1 { resetPan() }
                    }
                }
                .accessibilityLabel(Text("rater.thread.photo", bundle: .module))

            HStack {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.body.weight(.semibold))
                        .frame(width: 36, height: 36)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .accessibilityLabel(Text("rater.form.done", bundle: .module))

                Spacer()

                ShareLink(
                    item: Image(platformImage: image),
                    preview: SharePreview(Text("rater.thread.photo", bundle: .module), image: Image(platformImage: image))
                ) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.body.weight(.semibold))
                        .frame(width: 36, height: 36)
                        .background(.ultraThinMaterial, in: Circle())
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal)
            .padding(.top, 8)
        }
        .preferredColorScheme(.dark)
    }

    private func resetPan() {
        offset = .zero
        settledOffset = .zero
    }
}

// MARK: - Composer

/// The pictures waiting to go with the next message, and the button that adds more.
struct ComposerPhotoButton: View {
    @Binding var images: [Attachment]
    let maxCount: Int
    let maxDimension: CGFloat
    let quality: CGFloat
    let accent: Color
    let onError: (String) -> Void

    @State private var selection: [PhotosPickerItem] = []
    @State private var isProcessing = false

    var body: some View {
        // PhotosPicker's label closure isn't MainActor-isolated on older SDKs, so read
        // state up front — the same as AttachmentPicker.
        let processing = isProcessing
        return PhotosPicker(
            selection: $selection,
            maxSelectionCount: max(maxCount - images.count, 1),
            matching: .images,
            photoLibrary: .shared()
        ) {
            Group {
                if processing {
                    ProgressView()
                } else {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 22))
                }
            }
            .frame(width: 32, height: 32)
        }
        .tint(accent)
        .disabled(isProcessing || images.count >= maxCount)
        .accessibilityLabel(Text("rater.thread.addPhoto", bundle: .module))
        .onChange(of: selection) { _, items in
            guard !items.isEmpty else { return }
            Task { await load(items) }
        }
    }

    private func load(_ items: [PhotosPickerItem]) async {
        isProcessing = true
        defer {
            isProcessing = false
            selection = []
        }
        for item in items {
            guard images.count < maxCount else { break }
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else { continue }
                let attachment = try await Task.detached(priority: .userInitiated) {
                    try Attachment.make(fromImageData: data, maxDimension: maxDimension, quality: quality)
                }.value
                images.append(attachment)
            } catch {
                onError(String(localized: "rater.form.imageFailed",
                               defaultValue: "One image couldn't be read. Try another one.", bundle: .module))
            }
        }
    }
}

/// Thumbnails of the pictures in the composer, each with a remove button.
struct ComposerImageStrip: View {
    @Binding var images: [Attachment]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(images) { attachment in
                    ZStack(alignment: .topTrailing) {
                        Group {
                            if let data = attachment.thumbnail ?? Optional(attachment.data),
                               let image = PlatformImage(data: data) {
                                Image(platformImage: image).resizable().scaledToFill()
                            } else {
                                Color.secondary.opacity(0.2)
                            }
                        }
                        .frame(width: 56, height: 56)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                        Button {
                            images.removeAll { $0.id == attachment.id }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, .black.opacity(0.6))
                        }
                        .offset(x: 5, y: -5)
                        .accessibilityLabel(Text("rater.thread.removePhoto", bundle: .module))
                    }
                    .padding(.top, 5)
                    .padding(.trailing, 5)
                }
            }
        }
    }
}
