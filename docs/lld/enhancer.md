# LLD: Prompt enhancer

Module context: `MCEnhancer` (prompt packs and request construction), `MCGeneration` (enhancer lease), `MCEngine` chat client and `MCApp` Enhance presentation. Implements HLD D11, D36 and D67–D69.

The pre-split enhancer evaluation and candidate history are archived privately in `fearless-holdings/mlx-create-private` at tag `archive/pre-split-2026-12-02`. They are not part of the public tree.

## 1. Model selection (D68, D69)

The community edition ships no catalog: Enhance uses the local language model chosen in Settings. Resolution is:

1. a model the edition's `ModelManagementHooks.enhancerStatus` supplies (an `LLMStatus`, HLD §6, Extension points), when one is installed;
2. the chosen local non-image engine model that lists `chat`.

The community edition sets no `enhancerStatus`; the pro edition supplies its catalog enhancer or agent there (mlx-create-pro: docs/lld/enhancer.md). Chat has the stricter requirement that the local model also lists `vision`; Enhance does not. Choosing `none` in Settings disables the local fallback. The choice is stored in `localLanguageModelID`; an absent key means automatic selection of the first suitable engine entry.

A Gemma 4 pack must be uniformly quantized: every layer at the pack's global group size and bits. A mixed pack can load and list `vision` while every request fails, so a candidate must be run, never trusted from its model-list entry (see `docs/lld/agent.md` §1.1).

## 2. Gate (pro edition, D69)

The enhancer gate (`scripts/enhancer-gate/`: load, complete rewrites, trigger words kept verbatim, first-text and total timings) is part of the pro edition's curation of the models it lists. Its purpose, method and runner are in mlx-create-pro: docs/lld/enhancer.md. The core's check of the chat path is the engine contract suite's chat probes (`docs/lld/engine-contract.md`).

## 3. Enhance flow (as built)

Verified against `Sources/MCGeneration/EnhancerLease.swift`, `Sources/MCEngine/EngineClient.swift`, `Sources/MCEngine/ChatStream.swift`, `Sources/MCEngine/MemoryTier.swift` and `Sources/MCApp/AppModel+Enhance.swift`.

- **Lease.** `JobExecutor.withEnhancerLease` sets its flag first, so the queue claims no new job and model switches wait. It waits for the running image to finish, and queued jobs keep their order. `body` runs the chat call. Release runs even when `body` throws or the caller is cancelled, and then asks the executor to run the edition's idle work if it is due (`kickIfIdleWorkDue()`; the core has none).
- **Residency.** `MemoryTier.maxResidentModels` is 1 below 24 GiB, 2 below 48 GiB, and 3 otherwise. Below 24 GiB the lease unloads each resident model except the enhancer, then loads the enhancer. Release unloads the enhancer and re-warms the image model only when the queue is empty and no model switch is waiting. At 24 GiB and above, the enhancer loads only if it is not already resident, no model is unloaded, and release leaves the enhancer resident.
- **Engine calls.** `EngineClient` calls `POST v1/load-model` and `POST v1/unload-model` with the model id, and `GET v1/models` for loaded state. The chat call is `POST v1/chat/completions` through `ChatRequest`, which sends `stream: true`, `enable_thinking: false`, `temperature` 0.7, `top_p` 0.9 and `max_tokens` 400 by default.
- **Memory failure.** When the enhancer load throws `EngineError.outOfMemory`, the lease clears `enhancerLoaded`, unloads the resident models and throws `EngineError.enhancerOutOfMemory`. A chat call that the engine reports as out of memory maps to the same error.
- **Pinned context.** The engine pins an automatic context once at model load from the memory free then (`pinAutoContext`, upstream `src/server.zig` at v26.10.3). A chat HTTP 400 `exceeds maximum context length` makes the lease unload the LLM, evict the other residents, reload it and run the body once more; a second overflow propagates. Enhance shows the prompt-enhancer memory wording, while Chat maps the same failure to its agent wording (docs/lld/agent.md §8).
- **UI.** `enhanceWillReloadImageModel` is true below 24 GiB and drives the one-time note that the image model will reload. With no enhancer at all, as in community without a suitable local model, the Enhance button is disabled. An edition whose `enhancerStatus` names a model that is not installed keeps the button enabled; the press then runs `ModelManagementHooks.enhancerMissing`, which can present its own sheet through `AppModel.extensionSheet` (the pro install sheet). With no hook the press does nothing.
- **LoRA context.** `AppModel.enhancementLoRAs()` sends each active LoRA's name and trigger words. Example prompts come from the edition's `LoRAHooks.examplePrompts`; the core has none (the pro edition reads them from `lora_source`).
- **Packs.** `MCEnhancer` loads `Resources/Packs/<familyID>.json` for each family that ships one. Pack examples are SFW. `PromptEnhancer.fidelityRule` is shared with the Chat agent: keep the user's subject and every requested detail, including text that must appear in the picture, without changing what was asked.
- **Reply handling.** The reply is handed back as soon as the enhancer is unloaded; the image model re-warm runs afterwards in its own task, and the lease flag stays set until it ends. A stream ending with `finish_reason: "length"` fails with `chatOutputTruncated` and never becomes a card.

## 4. Real-engine smoke record (2026-10-21)

Pinned engine `v26.10.2`, launched by `EngineSupervisor` with a private `HOME`, per-launch key, `--api-key-strict` and `--max-resident-models 1`, tier forced to 16 GiB on a 48 GiB Mac. Krea 2 Turbo was the image model.

Exercised against the real engine: `EngineClient` (`models`, `load`, `streamChat`, `generateImage`), `PromptEnhancer.request`, `JobExecutor.withEnhancerLease`, `EnhancementCleaner.clean` and `MetadataCodec.embed`/`read`.

- **Enhance.** `woman in a cafe, film grain` came back as `woman in a cafe, film grain, soft natural light, shallow depth of field, 50mm lens`. First token 0.24 s, stream done 0.42 s.
- **Residency.** Before the lease Krea was loaded. Inside the lease body only the enhancer was loaded. After release the enhancer was unloaded and Krea was loaded again. The whole lease took 1.13 s.
- **Provenance.** A 512×512 image at seed 42 took 8.76 s. Reading the PNG back gave `originalPrompt = "woman in a cafe, film grain"` and `prompt` equal to the enhanced text.
- The engine was stopped and `pgrep mlx-serve` was empty afterwards.

Not exercised there: the `AppModel` wrapper and the `JobQueue` image path. They are covered by app tests with a stub engine. The smoke used the pre-split enhancer pack; its numbers do not carry over to another model.

## 5. Re-check conditions

Re-run the engine contract suite's chat probes and an Enhance smoke on the real engine when any of these changes:

- a bundled prompt pack or the shared fidelity rule;
- the pinned engine version;
- the target memory tier or residency policy.

Gating a model for a catalog, and its licence read under D67, are the pro edition's (mlx-create-pro: docs/lld/enhancer.md).
