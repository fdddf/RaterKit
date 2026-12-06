import Foundation

// The server speaks snake_case. Every type spells out its CodingKeys instead of
// using `.convertFromSnakeCase` — an explicit mapping breaks the build when a field
// is renamed, whereas a key strategy silently decodes nothing.

/// Response of `GET /v1/config`.
struct RemoteConfigResponse: Codable, Sendable, Equatable {
    var enabled: Bool
    var variant: String
    var appStoreID: String?
    var prompt: Prompt?
    var feedback: Feedback?
    var rules: RemoteRules?

    struct Prompt: Codable, Sendable, Equatable {
        var title: String
        var message: String
        var rateLabel: String
        var feedbackLabel: String
        var laterLabel: String

        enum CodingKeys: String, CodingKey {
            case title, message
            // The wire names predate the Rate / Feedback split and are kept so every
            // client already in the field keeps decoding the same response.
            case rateLabel = "positive_label"
            case feedbackLabel = "negative_label"
            case laterLabel = "later_label"
        }
    }

    struct Feedback: Codable, Sendable, Equatable {
        var title: String?
        var message: String?
        var categories: [FeedbackCategory]
        var emailRequired: Bool

        enum CodingKeys: String, CodingKey {
            case title, message, categories
            case emailRequired = "email_required"
        }
    }

    enum CodingKeys: String, CodingKey {
        case enabled, variant, prompt, feedback, rules
        case appStoreID = "app_store_id"
    }
}

/// Request body of `POST /v1/feedback`.
struct FeedbackSubmissionBody: Encodable, Sendable {
    var idempotencyKey: String
    var message: String
    var category: String?
    var email: String?
    var attachmentCount: Int
    var device: DiagnosticsPayload
    var metadata: [String: String]?

    enum CodingKeys: String, CodingKey {
        case message, category, email, device, metadata
        case idempotencyKey = "idempotency_key"
        case attachmentCount = "attachment_count"
    }
}

/// Response of `POST /v1/feedback`.
struct FeedbackSubmissionResponse: Decodable, Sendable {
    var id: String
    var uploadToken: String?
    var expiresAt: Int
    var maxAttachmentBytes: Int
    var duplicate: Bool

    enum CodingKeys: String, CodingKey {
        case id, duplicate
        case uploadToken = "upload_token"
        case expiresAt = "expires_at"
        case maxAttachmentBytes = "max_attachment_bytes"
    }
}

/// Request body of `POST /v1/telemetry`.
struct TelemetryBody: Encodable, Sendable {
    var events: [Event]

    struct Event: Encodable, Sendable {
        var kind: String
        var appVersion: String?
        var variant: String?
        var locale: String?

        enum CodingKeys: String, CodingKey {
            case kind, variant, locale
            case appVersion = "app_version"
        }
    }
}

/// The server's uniform error envelope.
struct APIErrorBody: Decodable, Sendable {
    struct Detail: Decodable, Sendable {
        var code: String
        var message: String
    }
    var error: Detail
}

// MARK: - Conversations

/// One thread in `GET /v1/threads`: a feedback this device sent, and where it stands.
struct ThreadSummary: Decodable, Sendable, Equatable, Identifiable {
    var id: String
    var createdAt: Date
    var lastMessageAt: Date
    /// `open` or `resolved`. Anything else reads as open.
    var status: String
    var category: String?
    /// The latest message, cut short by the server.
    var preview: String
    /// Who spoke last: `user` or `admin`.
    var lastAuthor: String
    var unreadCount: Int

    var isResolved: Bool { status == "resolved" }

    enum CodingKeys: String, CodingKey {
        case id, status, category, preview
        case createdAt = "created_at"
        case lastMessageAt = "last_message_at"
        case lastAuthor = "last_author"
        case unreadCount = "unread_count"
    }
}

/// Response of `GET /v1/threads`.
struct ThreadPage: Decodable, Sendable {
    var items: [ThreadSummary]
    /// Pass back as `before` for the next page; nil on the last one.
    var nextBefore: Int64?

    enum CodingKeys: String, CodingKey {
        case items
        case nextBefore = "next_before"
    }
}

/// A picture in a conversation — one of the feedback's screenshots, or one sent with a
/// message. Fetched by id through `GET /v1/threads/:id/attachments/:attachmentID`.
struct ThreadAttachment: Decodable, Sendable, Equatable, Identifiable {
    var id: String
    var contentType: String
    var bytes: Int

    enum CodingKeys: String, CodingKey {
        case id, bytes
        case contentType = "content_type"
    }
}

/// The header of `GET /v1/threads/:id` — the summary plus the opening message in full.
struct ThreadDetail: Decodable, Sendable, Equatable {
    var summary: ThreadSummary
    var message: String
    var attachmentCount: Int
    /// The feedback's screenshots. Empty from a server that predates pictures in
    /// conversations, which reports only `attachmentCount`.
    var attachments: [ThreadAttachment]

    enum CodingKeys: String, CodingKey {
        case message, attachments
        case attachmentCount = "attachment_count"
    }

    init(from decoder: any Decoder) throws {
        // The server flattens the summary fields into the same object.
        summary = try ThreadSummary(from: decoder)
        let container = try decoder.container(keyedBy: CodingKeys.self)
        message = try container.decode(String.self, forKey: .message)
        attachmentCount = try container.decode(Int.self, forKey: .attachmentCount)
        attachments = try container.decodeIfPresent([ThreadAttachment].self, forKey: .attachments) ?? []
    }
}

/// One message after the feedback itself.
struct ThreadMessage: Decodable, Sendable, Equatable, Identifiable {
    /// Ordering, and the cursor for `after=` and the read marker.
    var seq: Int64
    var id: String
    /// `user` or `admin`.
    var author: String
    /// Empty for a message that is only pictures.
    var body: String
    var createdAt: Date
    var attachments: [ThreadAttachment]

    var isFromUser: Bool { author == "user" }

    enum CodingKeys: String, CodingKey {
        case seq, id, author, body, attachments
        case createdAt = "created_at"
    }

    init(seq: Int64, id: String, author: String, body: String, createdAt: Date,
         attachments: [ThreadAttachment] = []) {
        self.seq = seq
        self.id = id
        self.author = author
        self.body = body
        self.createdAt = createdAt
        self.attachments = attachments
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        seq = try container.decode(Int64.self, forKey: .seq)
        id = try container.decode(String.self, forKey: .id)
        author = try container.decode(String.self, forKey: .author)
        body = try container.decode(String.self, forKey: .body)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        attachments = try container.decodeIfPresent([ThreadAttachment].self, forKey: .attachments) ?? []
    }
}

/// Response of `GET /v1/threads/:id`.
struct ThreadResponse: Decodable, Sendable {
    var thread: ThreadDetail
    var messages: [ThreadMessage]
}

/// Request body of `POST /v1/threads/:id/messages`.
struct ThreadMessageBody: Encodable, Sendable {
    var idempotencyKey: String
    var body: String
    /// Upload keys of the pictures already sent with `PUT /v1/threads/:id/uploads/:key`.
    var attachments: [String] = []

    enum CodingKeys: String, CodingKey {
        case body, attachments
        case idempotencyKey = "idempotency_key"
    }
}

/// Response of `POST /v1/threads/:id/messages`.
struct ThreadMessageResponse: Decodable, Sendable {
    var message: ThreadMessage
}

/// Response of `GET /v1/inbox`.
struct InboxResponse: Decodable, Sendable, Equatable {
    var unreadCount: Int
    var unreadThreads: Int

    enum CodingKeys: String, CodingKey {
        case unreadCount = "unread_count"
        case unreadThreads = "unread_threads"
    }
}
