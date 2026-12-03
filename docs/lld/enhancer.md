# LLD: Prompt enhancer

Module context: `MCEnhancer` (prompt packs and request construction), `MCGeneration` (enhancer lease), `MCEngine` chat client and `MCApp` Enhance presentation. Implements HLD D11, D36 and D67/D68.

The pre-split enhancer evaluation and candidate history are archived privately in `fearless-holdings/mlx-create-private` at tag `archive/pre-split-2026-12-02`. They are not part of the public tree.

## 1. Model selection (D67/D68)

The pro catalog lists one vision-capable local language model as the agent (D67); the same model may serve Enhance. The community edition ships no catalog entry: Enhance uses the local language model chosen in Settings. Resolution is:

1. a catalog enhancer, when the edition supplies one;
2. a catalog agent, when the edition supplies one;
3. the chosen local non-image engine model that lists `chat`.

Chat has the stricter requirement that the local model also lists `vision`; Enhance does not. Choosing `none` in Settings disables the local fallback. The choice is stored in `localLanguageModelID`; an absent key means automatic selection of the first suitable engine entry.

A Gemma 4 pack must be uniformly quantized: every layer at the pack's global group size and bits. A mixed pack can load and list `vision` while every request fails, so a candidate must be run, never trusted from its model-list entry (see `docs/lld/agent.md` §1).

## 2. Gate purpose

`scripts/enhancer-gate/run_gate.py` is now a neutral request and timing harness. It answers:

- whether the candidate loads in the pinned engine;
- whether the bundled prompt packs produce complete, untruncated rewrites for ordinary prompts;
- whether trigger words survive verbatim;
- whether first-text and total timings meet the interactive-use bar.

The gate uses the neutral probe set only and scores no content categories (D67). Quality or prompt-fidelity scoring remains a separate blind human review when a candidate or pack changes.

## 3. Method

The runner launches mlx-serve exactly as the app does: loopback only, a per-launch key through `--api-key-env` with `--api-key-strict`, a private `HOME`, weights symlinked as `.mlx-serve/models`, and `--max-resident-models 1`. It loads one candidate, sends the recorded requests in `scripts/enhancer-gate/requests.json`, streams each reply with thinking disabled, and writes raw output, finish reason, reasoning-marker visibility, first-text seconds and total seconds to the requested JSON file.

Run it from an Eval Python cell:

```python
import os, runpy, sys
sys.argv = [
    "run_gate.py",
    "--engine", os.environ["MLXC_ENGINE_BIN"],
    "--weights", "/path/to/weights",
    "--model-id", "ORG/NAME",
    "--out", "/tmp/enhancer-gate/result.json",
    "--workdir", "/tmp/enhancer-gate/run",
]
try:
    runpy.run_path("scripts/enhancer-gate/run_gate.py", run_name="__main__")
except SystemExit as exit_status:
    print("exit", exit_status.code)
```

`--requests` can point at a replacement request file and `--limit` shortens a smoke run. The request file is regenerated from the bundled packs whenever their text changes; it contains neutral prompts only.

## 4. Enhance flow (as built)

Verified against `Sources/MCGeneration/EnhancerLease.swift`, `Sources/MCEngine/EngineClient.swift`, `Sources/MCEngine/ChatStream.swift`, `Sources/MCEngine/MemoryTier.swift` and `Sources/MCApp/AppModel+Enhance.swift`.

- **Lease.** `JobExecutor.withEnhancerLease` sets its flag first, so the queue claims no new job and model switches wait. It waits for the running image to finish, and queued jobs keep their order. `body` runs the chat call. Release runs even when `body` throws or the caller is cancelled.
- **Residency.** `MemoryTier.maxResidentModels` is 1 below 24 GiB, 2 below 48 GiB, and 3 otherwise. Below 24 GiB the lease unloads each resident model except the enhancer, then loads the enhancer. Release unloads the enhancer and re-warms the image model only when the queue is empty and no model switch is waiting. At 24 GiB and above, the enhancer loads only if it is not already resident, no model is unloaded, and release leaves the enhancer resident.
- **Engine calls.** `EngineClient` calls `POST v1/load-model` and `POST v1/unload-model` with the model id, and `GET v1/models` for loaded state. The chat call is `POST v1/chat/completions` through `ChatRequest`, which sends `stream: true`, `enable_thinking: false`, `temperature` 0.7, `top_p` 0.9 and `max_tokens` 400 by default.
- **Memory failure.** When the enhancer load throws `EngineError.outOfMemory`, the lease clears `enhancerLoaded`, unloads the resident models and throws `EngineError.enhancerOutOfMemory`. A chat call that the engine reports as out of memory maps to the same error.
- **UI.** `enhanceWillReloadImageModel` is true below 24 GiB and drives the one-time note that the image model will reload. With a catalog enhancer or agent that is not installed, the Enhance button stays enabled and its press presents the install sheet; with no enhancer at all, as in community without a suitable local model, it is disabled.
- **Packs.** `MCEnhancer` loads `Resources/Packs/<familyID>.json` for each family that ships one. Pack examples are SFW. `PromptEnhancer.fidelityRule` is shared with the Chat agent: keep the user's subject and every requested detail, including text that must appear in the picture, without changing what was asked.
- **Reply handling.** The reply is handed back as soon as the enhancer is unloaded; the image model re-warm runs afterwards in its own task, and the lease flag stays set until it ends. A stream ending with `finish_reason: "length"` fails with `chatOutputTruncated` and never becomes a card.

## 5. Real-engine smoke record (2026-10-21)

Pinned engine `v26.10.2`, launched by `EngineSupervisor` with a private `HOME`, per-launch key, `--api-key-strict` and `--max-resident-models 1`, tier forced to 16 GiB on a 48 GiB Mac. Krea 2 Turbo was the image model.

Exercised against the real engine: `EngineClient` (`models`, `load`, `streamChat`, `generateImage`), `PromptEnhancer.request`, `JobExecutor.withEnhancerLease`, `EnhancementCleaner.clean` and `MetadataCodec.embed`/`read`.

- **Enhance.** `woman in a cafe, film grain` came back as `woman in a cafe, film grain, soft natural light, shallow depth of field, 50mm lens`. First token 0.24 s, stream done 0.42 s.
- **Residency.** Before the lease Krea was loaded. Inside the lease body only the enhancer was loaded. After release the enhancer was unloaded and Krea was loaded again. The whole lease took 1.13 s.
- **Provenance.** A 512×512 image at seed 42 took 8.76 s. Reading the PNG back gave `originalPrompt = "woman in a cafe, film grain"` and `prompt` equal to the enhanced text.
- The engine was stopped and `pgrep mlx-serve` was empty afterwards.

Not exercised there: the `AppModel` wrapper and the `JobQueue` image path. They are covered by app tests with a stub engine. The smoke used the pre-split enhancer pack; re-run the neutral gate before relying on its numbers for a new candidate.

## 6. Re-check conditions

Re-run the neutral gate and review its outputs when any of these changes:

- the enhancer or agent model candidate;
- a bundled prompt pack or the shared fidelity rule;
- the pinned engine version;
- the target memory tier or residency policy.

A candidate for the pro catalog also needs the legal and license read required by D67 before release.
