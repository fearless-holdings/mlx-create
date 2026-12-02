import Foundation
import GRDB
import Testing

@testable import MCLibrary

@Suite struct StyleWordingMigrationTests {
    @Test func terminologyIsRewrittenOutsideQuotedNames() {
        #expect(
            StyleWordingMigration.rewrite(
                #"LoRA "My LoRA" is no longer in your LoRA library. Import it again, then press Try Again."#
            ) == #"The style "My LoRA" is no longer in your library. Import it again, then press Try Again."#)
        #expect(
            StyleWordingMigration.rewrite(
                "This job carries 3 LoRAs and a job can use at most 2. Remove some from the stack, then generate again.")
                == "This job carries 3 styles and a job can use at most 2. Remove some from the stack, then generate again.")
        #expect(
            StyleWordingMigration.rewrite("The LoRA could not be copied into the library: Permission denied")
                == "The style could not be copied into the library: Permission denied")
    }

    @Test func interpolatedNamesSurviveQuotesAndFixedWording() {
        #expect(
            StyleWordingMigration.rewrite(
                #"LoRA "Retro "LoRA" Grain" is no longer in your LoRA library. Import it again, then press Try Again."#
            ) == #"The style "Retro "LoRA" Grain" is no longer in your library. Import it again, then press Try Again."#)
        #expect(
            StyleWordingMigration.rewrite(
                #"LoRA "From your style library" changed after it was imported. Remove it from the stack or import it again, then generate again."#
            )
                == #"The style "From your style library" changed after it was imported. Remove it from the stack or import it again, then generate again."#
        )
        #expect(
            StyleWordingMigration.rewrite(
                #"This model can't use "Retro "LoRA" Grain". Remove it from the LoRA stack, then generate again."#
            ) == #"This model can't use "Retro "LoRA" Grain". Remove it from the style stack, then generate again."#)
    }

    @Test func v14RewritesStoredFailureErrorAndDownloadWording() async throws {
        let root = try LibraryStoreTests.tempRoot()
        let models = root.appending(path: "Models")
        let paths = LibraryPaths(root: root, modelsRoot: models)
        let collectionID = UUID()
        let jobID = UUID()
        let request = try JSONCoding.encode(LibraryStoreTests.request())
        let failure = try JSONCoding.encode(
            JobFailure(
                message: #"LoRA "My LoRA" is no longer in your LoRA library. Import it again, then press Try Again."#,
                retryable: true))
        let download = ChatDownload(
            text: "I can fetch a LoRA for this.",
            items: [],
            state: .failed(message: "That LoRA is no longer offered."),
            pendingRequest: "paint a fox")
        let downloadBody = try ChatMessageBody.download(download).encodedBody()
        let errorBody = try ChatMessageBody.error(
            ChatFailure(text: "The image engine could not use a LoRA with this model. Remove or replace it and try again.")
        ).encodedBody()

        do {
            let queue = try DatabaseQueue(path: paths.database.path)
            try LibraryStore.migrator.migrate(queue, upTo: "v13-job-position-dedup")
            try await queue.write { db in
                try db.execute(
                    sql: "INSERT INTO collection (id, name, is_default, created_at) VALUES (?, 'Default', 1, ?)",
                    arguments: [collectionID.uuidString, Date()])
                try db.execute(
                    sql: """
                        INSERT INTO job (id, collection_id, mode, request, batch_count, seed_policy, status, position, failure)
                        VALUES (?, ?, 't2i', ?, 1, 'random', 'failed', 1, ?)
                        """,
                    arguments: [jobID.uuidString, collectionID.uuidString, request, failure])
                for (kind, body) in [("download", downloadBody), ("error", errorBody)] {
                    try db.execute(
                        sql: """
                            INSERT INTO chat_message (collection_id, author, kind, body, job_id, created_at)
                            VALUES (?, 'agent', ?, ?, NULL, ?)
                            """,
                        arguments: [collectionID.uuidString, kind, body, Date()])
                }
            }
        }

        let store = try LibraryStore(libraryRoot: root, modelsRoot: models)
        #expect(
            try await store.job(id: jobID)?.failure?.message
                == #"The style "My LoRA" is no longer in your library. Import it again, then press Try Again."#)
        let messages = try await store.chatMessages(collectionID: collectionID, limit: 10)
        #expect(messages.count == 2)
        guard case .download(let card) = messages[0].body, case .error(let error) = messages[1].body else {
            Issue.record("the migrated chat bodies changed kind or order")
            return
        }
        #expect(card.text == "I can fetch a LoRA for this.")
        #expect(card.state == .failed(message: "That style is no longer offered."))
        #expect(error.text == "The image engine could not use a style with this model. Remove or replace it and try again.")
    }
}
