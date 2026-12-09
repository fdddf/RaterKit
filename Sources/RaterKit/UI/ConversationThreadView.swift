import SwiftUI

/// One conversation: the feedback that started it, everything said since, and a box to
/// write back. Polls while on screen.
struct ConversationThreadView: View {
    @State private var model: ConversationThreadModel
    @State private var rater = Rater.shared
    @State private var failedMessage: OutgoingMessage?
    @State private var viewedImage: ViewedImage?
    @State private var imageError: String?
    @FocusState private var isComposerFocused: Bool

    init(threadID: String, summary: ThreadSummary?) {
        _model = State(initialValue: ConversationThreadModel(threadID: threadID, summary: summary))
    }

    private var accent: Color { rater.currentTheme.accent }

    var body: some View {
        Group {
            if model.detail == nil, let error = model.errorMessage {
                ContentUnavailableView {
                    Label {
                        Text("rater.conversations.loadFailed", bundle: .module)
                    } icon: {
                        Image(systemName: "exclamationmark.bubble")
                    }
                } description: {
                    Text(error)
                } actions: {
                    Button {
                        Task { await model.refresh() }
                    } label: {
                        Text("rater.conversations.retry", bundle: .module)
                    }
                }
            } else {
                transcript
            }
        }
        .navigationTitle(title)
        .raterInlineTitle()
        .task { await model.run() }
        .raterFullScreenCover(item: $viewedImage) { viewed in
            ThreadImageViewer(image: viewed.image)
                .raterSheetSize(minWidth: 720, minHeight: 540)
        }
        .confirmationDialog(
            Text("rater.thread.notSent", bundle: .module),
            isPresented: Binding(get: { failedMessage != nil }, set: { if !$0 { failedMessage = nil } }),
            titleVisibility: .visible,
            presenting: failedMessage
        ) { message in
            Button {
                Task { await model.retry(message) }
            } label: {
                Text("rater.conversations.retry", bundle: .module)
            }
            Button(role: .destructive) {
                Task { await model.discard(message) }
            } label: {
                Text("rater.thread.discard", bundle: .module)
            }
        }
    }

    private var title: Text {
        let summary = model.detail?.summary ?? model.summary
        if let label = rater.categoryLabel(for: summary?.category) {
            return Text(label)
        }
        return Text("rater.form.title", bundle: .module)
    }

    // MARK: - Transcript

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 10) {
                    if let detail = model.detail {
                        Bubble(isMine: true, accent: accent) {
                            media(detail.attachments.map(ThreadImageSource.remote))
                        } content: {
                            VStack(alignment: .leading, spacing: 6) {
                                LinkedText(text: detail.message, linkColor: .white)
                                // A server without pictures in conversations only counts them.
                                if detail.attachments.isEmpty, detail.attachmentCount > 0 {
                                    Label {
                                        Text(detail.attachmentCount, format: .number)
                                    } icon: {
                                        Image(systemName: "photo.on.rectangle")
                                    }
                                    .font(.caption)
                                    .opacity(0.85)
                                }
                            }
                        } footer: {
                            Text(detail.summary.createdAt, format: .dateTime.month().day().hour().minute())
                        }
                    } else {
                        ProgressView().padding(.top, 40)
                    }

                    ForEach(model.messages) { message in
                        Bubble(isMine: message.isFromUser, accent: accent, hasText: !message.body.isEmpty) {
                            media(message.attachments.map(ThreadImageSource.remote))
                        } content: {
                            LinkedText(text: message.body, linkColor: message.isFromUser ? .white : accent)
                        } footer: {
                            Text(message.createdAt, format: .dateTime.month().day().hour().minute())
                        }
                        .id(message.id)
                    }

                    ForEach(model.outgoing) { message in
                        outgoingBubble(message).id(message.id)
                    }

                    if model.isResolved {
                        Text("rater.thread.resolvedNote", bundle: .module)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                            .padding(.top, 8)
                    }

                    Color.clear.frame(height: 1).id(Self.bottomID)
                }
                .padding(.horizontal)
                .padding(.vertical, 12)
                .textSelection(.enabled)
            }
            .defaultScrollAnchor(.bottom)
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) { composer }
            .onChange(of: model.messages.count + model.outgoing.count) {
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(Self.bottomID, anchor: .bottom) }
            }
            .onChange(of: isComposerFocused) { _, focused in
                guard focused else { return }
                // Wait for the keyboard to settle, then keep the latest message in view.
                Task {
                    try? await Task.sleep(for: .milliseconds(300))
                    withAnimation { proxy.scrollTo(Self.bottomID, anchor: .bottom) }
                }
            }
        }
    }

    private static let bottomID = "rater.thread.bottom"

    @ViewBuilder
    private func media(_ sources: [ThreadImageSource]) -> some View {
        if !sources.isEmpty {
            ThreadImageGrid(
                sources: sources,
                load: { [model] in try await model.imageData(for: $0) },
                onOpen: { viewedImage = ViewedImage(image: $0) }
            )
        }
    }

    private func outgoingBubble(_ message: OutgoingMessage) -> some View {
        let local = (message.pending.images ?? []).map {
            ThreadImageSource.local(id: $0.uploadKey, data: $0.data)
        }
        return Bubble(isMine: true, accent: accent, isFaded: true, hasText: !message.pending.body.isEmpty) {
            media(local)
        } content: {
            LinkedText(text: message.pending.body, linkColor: .white)
        } footer: {
            switch message.state {
            case .sending:
                Text("rater.thread.sending", bundle: .module)
            case .failed(let queued):
                Button {
                    failedMessage = message
                } label: {
                    Label {
                        if queued {
                            Text("rater.thread.queued", bundle: .module)
                        } else {
                            Text("rater.thread.notSent", bundle: .module)
                        }
                    } icon: {
                        Image(systemName: "exclamationmark.circle.fill")
                    }
                    .foregroundStyle(.red)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Composer

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !model.draftImages.isEmpty {
                ComposerImageStrip(images: $model.draftImages)
            }
            if let imageError {
                Label(imageError, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            composerRow
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private var composerRow: some View {
        HStack(alignment: .bottom, spacing: 8) {
            ComposerPhotoButton(
                images: $model.draftImages,
                maxCount: ConversationThreadModel.maxImages,
                maxDimension: rater.attachmentMaxDimension,
                quality: rater.attachmentQuality,
                accent: accent,
                onError: { imageError = $0 }
            )
            .padding(.bottom, 2)
            .onChange(of: model.draftImages.count) { imageError = nil }

            TextField(
                String(localized: "rater.thread.placeholder", defaultValue: "Write a reply…", bundle: .module),
                text: $model.draft,
                axis: .vertical
            )
            .lineLimit(1...6)
            .focused($isComposerFocused)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color.raterSecondaryFill)
            )

            Button {
                Task { await model.send() }
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 32))
                    .symbolRenderingMode(.hierarchical)
            }
            .tint(accent)
            .disabled(!model.canSend)
            .accessibilityLabel(Text("rater.form.send", bundle: .module))
        }
    }
}

/// A chat bubble. The user's own words sit on the trailing side in the accent color;
/// yours sit on the leading side in a neutral fill. Pictures sit above the words, outside
/// the colored fill, the way chat apps show them.
private struct Bubble<Media: View, Content: View, Footer: View>: View {
    let isMine: Bool
    let accent: Color
    var isFaded = false
    /// False for a message that is only pictures: no empty colored pill under them.
    var hasText = true
    @ViewBuilder let media: Media
    @ViewBuilder let content: Content
    @ViewBuilder let footer: Footer

    var body: some View {
        VStack(alignment: isMine ? .trailing : .leading, spacing: 3) {
            media
                .opacity(isFaded ? 0.6 : 1)

            if hasText { text }

            footer
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
        }
        .frame(maxWidth: .infinity, alignment: isMine ? .trailing : .leading)
        .padding(isMine ? .leading : .trailing, 48)
    }

    private var text: some View {
        content
            .font(.body)
            .foregroundStyle(isMine ? Color.white : Color.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(isMine ? accent : Color.raterSecondaryFill)
            )
            .opacity(isFaded ? 0.6 : 1)
    }
}

extension Bubble where Media == EmptyView {
    init(isMine: Bool, accent: Color, isFaded: Bool = false, hasText: Bool = true,
         @ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) {
        self.init(isMine: isMine, accent: accent, isFaded: isFaded, hasText: hasText,
                  media: { EmptyView() }, content: content, footer: footer)
    }
}
