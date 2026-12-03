import Foundation
import MCAgent
import MCFamilies
import MCLibrary

/// The `AgentContext` of one turn: the conversation's tail, the selectable models, the LoRAs the agent may name, the
/// referent image and the two flags (docs/lld/agent.md §7).
extension ChatModel {
    /// Builds the context the prompt request is made from. `history` is the conversation's tail before the new user
    /// message; `newUserText` is its text.
    func buildContext(history: [ChatMessageRecord], newUserText: String) async -> AgentContext {
        let guides = AgentGuides.bundled()
        let models = modelOptions(guides: guides)
        let loras = loraOptions(models: models, guides: guides)
        let referent = await referentImage()
        // Replayed turns look their model and LoRA keys up in these options, so the probe carries them already.
        let probe = AgentContext(
            turns: [], referent: referent, models: models, loras: loras, mayAsk: false,
            maxCount: min(4, app.extensions.generation.agentImageLimit))
        var turns = await agentTurns(history: history, newUserText: newUserText, context: probe)
        if let note = turnAgentNote, let index = turns.lastIndex(where: { $0.speaker == .user }) {
            turns[index] = AgentTurn(speaker: .user, text: turns[index].text + "\n\n" + note)
        }
        return AgentContext(
            turns: turns, referent: referent, models: models, loras: loras,
            mayAsk: mayAsk(history: history), maxCount: min(4, app.extensions.generation.agentImageLimit))
    }

    /// The image models the agent may choose, keyed `m1`, `m2`, …: installed models in picker order, then the options
    /// the edition adds, for example models it offers to download (D60, D69).
    private func modelOptions(guides: AgentGuides) -> [AgentModelOption] {
        var options = app.models.compactMap { model -> AgentModelOption? in
            guard ModelSelection.isSelectable(model), let family = model.family else { return nil }
            return AgentModelOption(
                key: "", source: .installed(model), family: family,
                guide: guides.familyGuide(family.id) ?? family.displayName)
        }
        options = options.enumerated().map { Self.rekeyed($0.element, key: "m\($0.offset + 1)") }
        if let extra = app.extensions.models.agentModelOptions {
            let added = extra(optionsContext(models: options, guides: guides))
            let first = options.count + 1
            options += added.enumerated().map { Self.rekeyed($0.element, key: "m\(first + $0.offset)") }
        }
        return options
    }

    private static func rekeyed(_ option: AgentModelOption, key: String) -> AgentModelOption {
        AgentModelOption(key: key, source: option.source, family: option.family, guide: option.guide)
    }

    /// What the edition's option hooks see of this turn.
    private func optionsContext(models: [AgentModelOption], guides: AgentGuides) -> AgentOptionsContext {
        AgentOptionsContext(
            messages: messages, models: models, loraRecords: app.loraRecords.filter { app.store.loraFileExists($0) },
            guides: guides)
    }

    /// The LoRAs the agent may name, keyed `l1`, `l2`, …, at most 12. The core offers the user's own LoRAs newest
    /// first; an edition may replace the list, for example to put curated entries first (D69). An entry that fits no
    /// model option is left out; legacy hidden rows never appear (`loraRecords` already excludes them). A record
    /// whose file is missing is not offered: the file is checked at turn time, since it can be gone or restored since
    /// the last library refresh.
    private func loraOptions(models: [AgentModelOption], guides: AgentGuides) -> [AgentLoRAOption] {
        let context = optionsContext(models: models, guides: guides)
        let options: [AgentLoRAOption]
        if let replace = app.extensions.models.agentLoRAOptions {
            options = replace(context)
        } else {
            options = context.loraRecords.sorted(by: { $0.createdAt > $1.createdAt }).compactMap { record in
                let keys = context.modelKeys(family: record.family, variant: record.variant)
                guard !keys.isEmpty else { return nil }
                return AgentLoRAOption(
                    key: "", modelKeys: keys, about: record.name, triggerWords: record.triggerWords, usualScale: 1.0,
                    source: .installed(
                        LoRAStackEntry(
                            id: record.id, name: record.name, sha256: record.sha256, weight: 1,
                            relativePath: record.relativePath)))
            }
        }
        return options.prefix(12).enumerated().map { index, option in
            AgentLoRAOption(
                key: "l\(index + 1)", modelKeys: option.modelKeys, about: option.about,
                triggerWords: option.triggerWords, usualScale: option.usualScale,
                source: option.source)
        }
    }

    /// The turns the prompt shows the agent: `history` mapped to user/agent speech, the new user text last. `.download`
    /// and `.error` bodies are never sent (KTD16); agent turns replay the object they wrote.
    private func agentTurns(history: [ChatMessageRecord], newUserText: String, context: AgentContext) async
        -> [AgentTurn]
    {
        var turns: [AgentTurn] = []
        for record in history {
            switch record.body {
            case .userText(let text):
                turns.append(AgentTurn(speaker: .user, text: text))
            case .agentText(let text):
                turns.append(
                    AgentTurn(
                        speaker: .agent,
                        text: AgentPrompt.replayedTurn(text: text, action: "say", job: nil, context: context)))
            case .question(let question):
                turns.append(
                    AgentTurn(
                        speaker: .agent,
                        text: AgentPrompt.replayedTurn(
                            text: question.text, action: "ask", job: nil, context: context)))
            case .result(let result):
                let job = try? await app.store.job(id: result.jobID)
                turns.append(
                    AgentTurn(
                        speaker: .agent,
                        text: AgentPrompt.replayedTurn(
                            text: result.text, action: "generate", job: job?.request, context: context)))
            case .miss(let miss):
                turns.append(
                    AgentTurn(
                        speaker: .agent,
                        text: AgentPrompt.replayedTurn(text: miss.text, action: "say", job: nil, context: context)))
            case .download, .error:
                continue
            }
        }
        turns.append(AgentTurn(speaker: .user, text: newUserText))
        return turns
    }

    /// The image the user's words can point at, in D57 order: the image shown large, then a single gallery selection,
    /// then the newest saved image of the conversation's newest `.result`. Its JPEG is attached when it encodes. The
    /// choices the user made are `isExplicit`; the last-image fallback is not, so the prompt can tell them apart.
    private func referentImage() async -> AgentReferent? {
        var image: LibraryImage?
        var explicit = false
        // A pinned referent (the check's image on Fix it) outranks everything (D59).
        if let turnReferentImageID, let pinned = try? await app.store.image(id: turnReferentImageID) {
            image = pinned
            explicit = true
        }
        // An auto-opened large view (D63) is not a choice the user made, but the picture on screen is still the
        // referent: it is implicit rather than explicit. Clearing the conversation must not make it disappear.
        if image == nil, let largeImageID, let large = try? await app.store.image(id: largeImageID) {
            image = large
            explicit = !largeOpenedAutomatically
        }
        if image == nil, app.gallerySelection.count == 1, let selected = app.gallerySelection.first,
            let picked = try? await app.store.image(id: selected)
        {
            image = picked
            explicit = true
        }
        if image == nil {
            for record in messages.reversed() {
                guard case .result(let result) = record.body,
                    let newest = (try? await app.store.images(jobID: result.jobID))?.last
                else { continue }
                image = newest
                break
            }
        }
        guard let image else { return nil }
        return AgentReferent(
            settings: image.settings, jpeg: await ChatJPEG.make(fileURL: app.fileURL(for: image)),
            isExplicit: explicit)
    }

    /// A second `.question` in a row is refused (KTD12): the agent must plan from the answer it already got.
    private func mayAsk(history: [ChatMessageRecord]) -> Bool {
        guard let last = history.last(where: { $0.author == .agent }) else { return true }
        if case .question = last.body { return false }
        return true
    }
}
