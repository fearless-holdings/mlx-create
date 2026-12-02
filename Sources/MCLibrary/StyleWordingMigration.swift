import Foundation
import GRDB

/// Rewrites the app-generated LoRA wording a v14 library may still hold in user-facing stored messages (D65).
/// Quoted spans are left alone: they can be part of a style's own name, which is data rather than terminology.
enum StyleWordingMigration {
    static func rewrite(_ text: String) -> String {
        var rewritten = ""
        var segment = ""
        var quoted = false

        func flushSegment() {
            guard !segment.isEmpty else { return }
            rewritten +=
                quoted
                ? segment
                : segment.replacingOccurrences(of: #"\bLoRAs\b"#, with: "styles", options: .regularExpression)
                    .replacingOccurrences(of: #"\bLoRA\b"#, with: "style", options: .regularExpression)
            segment = ""
        }

        for character in text {
            if character == "\"" {
                flushSegment()
                quoted.toggle()
                rewritten.append(character)
            } else {
                segment.append(character)
            }
        }
        flushSegment()
        guard rewritten != text else { return text }

        if rewritten.hasPrefix("Style \"") || rewritten.hasPrefix("style \"") {
            rewritten = "The style \"" + rewritten.dropFirst("style \"".count)
        }
        if let first = rewritten.first, first.isLowercase {
            rewritten.replaceSubrange(rewritten.startIndex...rewritten.startIndex, with: String(first).uppercased())
        }
        return
            rewritten
            .replacingOccurrences(of: "your style library", with: "your library")
            .replacingOccurrences(of: "the style library folder", with: "the styles library folder")
    }

    /// The v14 data migration: stored user-facing failure, error and download-card messages join the D65 rename.
    static func migrate(_ db: Database) throws {
        let jobRows = try Row.fetchAll(db, sql: "SELECT id, failure FROM job WHERE failure IS NOT NULL")
        for row in jobRows {
            guard let id: String = row["id"], let text: String = row["failure"],
                var failure = JSONCoding.decode(JobFailure.self, from: text)
            else { continue }
            let message = rewrite(failure.message)
            guard message != failure.message else { continue }
            failure.message = message
            try db.execute(
                sql: "UPDATE job SET failure = ? WHERE id = ?",
                arguments: [JSONCoding.encode(failure), id])
        }

        let messageRows = try Row.fetchAll(
            db, sql: "SELECT id, kind, body FROM chat_message WHERE kind IN ('error', 'download')")
        for row in messageRows {
            guard let id: Int64 = row["id"], let kind: String = row["kind"], let bodyText: String = row["body"],
                let body = ChatMessageBody.decode(kind: kind, bodyJSON: bodyText)
            else { continue }
            let rewritten: ChatMessageBody
            switch body {
            case .error(var failure):
                failure.text = rewrite(failure.text)
                rewritten = .error(failure)
            case .download(var card):
                card.text = rewrite(card.text)
                if case .failed(let message) = card.state {
                    card.state = .failed(message: rewrite(message))
                }
                rewritten = .download(card)
            default:
                continue
            }
            guard let encoded = try? rewritten.encodedBody(), encoded != bodyText else { continue }
            try db.execute(sql: "UPDATE chat_message SET body = ? WHERE id = ?", arguments: [encoded, id])
        }
    }
}
