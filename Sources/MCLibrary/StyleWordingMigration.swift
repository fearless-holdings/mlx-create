import Foundation
import GRDB

/// Rewrites the app-generated LoRA wording a v14 library may still hold in user-facing stored messages.
/// Only fixed message templates are rewritten; interpolated style names and agent prose are data and pass through verbatim.
enum StyleWordingMigration {
    private static let exactReplacements: [String: String] = [
        "The image engine could not use a LoRA with this model. Remove or replace it and try again.":
            "The image engine could not use a style with this model. Remove or replace it and try again.",
        "That LoRA is no longer offered.": "That style is no longer offered.",
        "This LoRA is no longer available.": "This style is no longer available.",
        "This LoRA needs a Civitai key. Add your key and try again.":
            "This style needs a Civitai key. Add your key and try again.",
        "Civitai no longer lists this LoRA.": "Civitai no longer lists this style.",
        "This file doesn't match any model family that accepts LoRAs.":
            "This file doesn't match any model family that accepts styles.",
    ]

    static func rewrite(_ text: String) -> String {
        if let rewritten = rewriteFailureTemplate(text) { return rewritten }
        if let rewritten = exactReplacements[text] { return rewritten }
        return rewriteFixedPrefixes(text)
    }

    /// The legacy failure templates, with their interpolated name or name list copied byte-for-byte.
    private static func rewriteFailureTemplate(_ text: String) -> String? {
        let missingPrefix = "LoRA \""
        let missingSuffix = "\" is no longer in your LoRA library. Import it again, then press Try Again."
        if text.hasPrefix(missingPrefix), text.hasSuffix(missingSuffix) {
            let name = String(text.dropFirst(missingPrefix.count).dropLast(missingSuffix.count))
            return "The style \"\(name)\" is no longer in your library. Import it again, then press Try Again."
        }

        let changedPrefix = "LoRA \""
        let changedSuffix = "\" changed after it was imported. Remove it from the stack or import it again, then generate again."
        if text.hasPrefix(changedPrefix), text.hasSuffix(changedSuffix) {
            let name = String(text.dropFirst(changedPrefix.count).dropLast(changedSuffix.count))
            return "The style \"\(name)\" changed after it was imported. Remove it from the stack or import it again, then generate again."
        }

        let rejectedPrefix = "This model can't use "
        let rejectedSuffix = ". Remove it from the LoRA stack, then generate again."
        if text.hasPrefix(rejectedPrefix), text.hasSuffix(rejectedSuffix) {
            var named = String(text.dropFirst(rejectedPrefix.count).dropLast(rejectedSuffix.count))
            if named == "a LoRA" { named = "a style" }
            return "This model can't use \(named). Remove it from the style stack, then generate again."
        }

        let countPrefix = "This job carries "
        let countSeparator = " LoRAs and a job can use at most "
        let countSuffix = ". Remove some from the stack, then generate again."
        if text.hasPrefix(countPrefix), text.hasSuffix(countSuffix) {
            let body = String(text.dropFirst(countPrefix.count).dropLast(countSuffix.count))
            let parts = body.components(separatedBy: countSeparator)
            if parts.count == 2, parts[0].allSatisfy(\.isNumber), parts[1].allSatisfy(\.isNumber) {
                return
                    "This job carries \(parts[0]) styles and a job can use at most \(parts[1]). Remove some from the stack, then generate again."
            }
        }

        let capacityPrefix = "A job can use up to "
        let capacitySuffix = " LoRAs. Remove one to add another."
        if text.hasPrefix(capacityPrefix), text.hasSuffix(capacitySuffix) {
            let capacity = String(text.dropFirst(capacityPrefix.count).dropLast(capacitySuffix.count))
            if !capacity.isEmpty, capacity.allSatisfy(\.isNumber) {
                return "A job can use up to \(capacity) styles. Remove one to add another."
            }
        }
        return nil
    }

    /// Fixed prefixes whose remainder is a size, count or underlying error reason, never wording the migration owns.
    private static func rewriteFixedPrefixes(_ text: String) -> String {
        let copyFailedPrefix = "The LoRA could not be copied into the library: "
        if text.hasPrefix(copyFailedPrefix) {
            return "The style could not be copied into the library: " + text.dropFirst(copyFailedPrefix.count)
        }
        if text.hasPrefix("This LoRA is ") {
            return "This style is " + text.dropFirst("This LoRA is ".count)
        }
        return text
    }

    /// The v14 data migration: stored user-facing failure, error and download-card messages use the current LoRA wording.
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
