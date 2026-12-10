# AGENTS.md: mlx-create

MLX Create is a native macOS app (macOS 26.2+, Apple Silicon, 16 GB minimum) for local, safe-for-work image generation. Inference runs in a bundled, pinned upstream `mlx-serve` binary, which the app drives over localhost HTTP/SSE. The community edition is built from source and uses model files the user supplies.

## Architecture

- Swift modules: `MCEngine`, `MCFamilies`, `MCLibrary`, `MCGeneration`, `MCEnhancer`, `MCAgent`, and `MCApp`.
- `MCEngine` owns the engine child process and its HTTP/SSE client.
- `MCFamilies` describes each supported model family's capabilities, sizes, and LoRA fingerprints.
- `MCLibrary` owns the SQLite library, file layout, thumbnails, and PNG metadata.
- `MCGeneration` owns job plans, queue execution, cancellation, and rendering.
- `MCEnhancer` and `MCAgent` own prompt enhancement and Chat planning.
- `MCApp` owns the UI and app composition.
- `Edition` and `AppExtensions` form the build-time extension seam. The community app uses the default empty extension set. Hook names stay neutral, and the core remains runnable without an extension implementation.

## Non-negotiables

1. **No content filtering of prompts or outputs and no refusal paths.** The app is safe for work by product scope and curation, not by runtime filtering. Do not add adult features or NSFW toggles.
2. **No inference in the app process.** All generation and language-model work goes through the engine child process.
3. **The engine is stock upstream.** Never vendor, patch, or commit `mlx-serve` source. Engine changes belong upstream and are consumed through a tagged release pinned in `engine.lock`.
4. **The engine is private:**
   - Always launch it with `--host 127.0.0.1` and a random per-launch key passed through the environment-variable API-key mechanism with strict key enforcement.
   - Upstream defaults to `0.0.0.0`, so never rely on defaults.
   - LAN sharing and discovery stay off.
5. **Nothing is written to `~/.mlx-serve`, and other tools' model folders are not scanned.**
   - Launch the engine with `HOME=<AppSupport>/Engine`.
   - Keep `Engine/.mlx-serve/models` as a symlink to `<Models>/Weights`.
6. **Only `.safetensors` weights.** Reject `.ckpt`, `.pt`, and `.bin`, because pickle formats can execute code.
7. **Privacy:** prompts, images, file names, and library contents never leave the device for this project's servers or analytics. Analytics, if present, are opt-in and content-free.
8. **Licenses:** never redistribute model weights. Any download flow must show the model license and require acceptance before downloading.
9. **Scope guards:** the executor accepts only text-to-image jobs, while the data model stays mode-agnostic. Expert sampler pickers, an Advanced panel, tags, ratings, smart collections, ControlNet, and adult features are out of scope.

## Engine facts

Read upstream source at the pinned tag, either on GitHub or in a throwaway clone outside this folder:

```sh
git clone --depth 1 --branch <tag> https://github.com/ddalcu/mlx-serve /tmp/mlx-serve-ref
```

Never add that clone to this repository. Re-check upstream behavior against the current pin before relying on line numbers.

### Request behavior

- Media endpoints are synchronous and handle one generation at a time. The app owns the queue.
- There is no batch-count field and no sampler field. A batch means several requests.
- Cancel by closing the connection, normally by cancelling the Swift task. The engine aborts the denoise loop when the client disconnects.
- Always send an explicit seed. The engine default is the constant `42`.
- SSE events are progress objects, error objects, and a final event carrying the base64 PNG.
- Step previews are currently a video-only upstream capability. The image client must tolerate preview fields being absent.

### LoRAs

- Request fields are `lora_paths` (a JSON array of absolute paths) and `lora_scales`.
- At most eight LoRAs per request. Scales from -20 through 20 are valid.
- The engine accepts LoRAs only from loopback callers.
- An incompatible LoRA with no matching modules returns HTTP 400 containing `no modules matching`.
- Pre-check compatibility locally from the safetensors header, using both key names and tensor shapes. The engine 400 is a backstop, not the primary check.
- LoRAs live under `Models/LoRAs/` in the community edition. The app scans that folder when the library opens and when the user refreshes the LoRA library.
- The unreferenced-file sweep removes only `.partial` leftovers and never deletes a `.safetensors` file.
- Family LoRA fingerprints live in `Sources/MCFamilies/Resources/families.json`. Derive a new fingerprint from a real LoRA header, never from guessed key names.

### Per-family controls

- Some families ignore `guidance_scale`, especially distilled and turbo models. Hide controls a family cannot use.
- Allowed sizes differ by family. Drive the UI from family capability records rather than hard-coding controls per screen.

### Other behavior

- `POST /v1/load-model` warms a model before use.
- `POST /v1/unload-model` frees it.
- `POST /v1/models/rescan` picks up new checkpoints or language models after files change. LoRAs need no rescan.
- The engine refuses a media model that does not fit with HTTP 503 and does not evict a resident chat model. The app unloads the language model and retries when needed.
- `GET /health` returns `status:"ok"` when the engine is ready.
- `POST /v1/chat/completions` streams OpenAI-style SSE.
- Prompt enhancement sends plain text with `enable_thinking: false`. The Chat agent sends image parts and a JSON-schema `response_format`; unconstrained replies can arrive fenced or invalid.
- A language-model pack must be uniformly quantized. A mixed pack can list `vision` while every request fails, so verify with a real request rather than trusting the listing.

## Engineering conventions

- Swift 6 with strict concurrency.
- Services are actors or `@Observable` types. Keep `@MainActor` in the UI layer rather than on domain services.
- SwiftUI first, with AppKit bridges where SwiftUI falls short: the collection-view gallery and zoomable canvas.
- SwiftUI's `Text("\(x)")` localizes an integer, so print pixel sizes and identifiers with `Text(verbatim:)`. Format decimals with `.formatted(.number.precision(.fractionLength(1)))`, not `String(format:)` when locale behavior matters.
- Views take spacing, radii, type, and color from `Sources/MCApp/Design/MCTokens.swift`. A literal value in a view needs a reason in a comment.
- SQLite uses GRDB with explicit migrations and FTS5 for prompt search. Do not use SwiftData.
- Inject PNG metadata without re-encoding: an A1111-compatible `parameters` text chunk plus an `mlx-create` JSON chunk. Generate thumbnails as HEIC through ImageIO.
- Respect memory-tier policies. On 16 GB machines, the enhancer language model and diffusion model are never resident together.
- User-facing errors must be actionable. Map engine failures such as out-of-memory, LoRA mismatch, and missing weights to plain-language recovery steps.
- The user-facing product name is "MLX Create". `mlx-create` remains the binary, bundle, application-support, defaults, keychain, and log identifier; identifiers are not display strings.
- Prefer boring, explicit code over abstraction. Add a protocol only at a named extension seam.
- Formatting follows `.swift-format` (4 spaces, 140 columns, otherwise swift-format defaults). Format with `git ls-files '*.swift' | xargs swift format format --in-place --configuration .swift-format`; check with `git ls-files '*.swift' | xargs swift format lint --strict --configuration .swift-format`. The lint command must print nothing.
- A JSON key that is not lowerCamelCase gets a `CodingKeys` case rather than a lint suppression.

## Commands

- Library tests: `swift test`. Tests that launch a real engine need `MLXC_ENGINE_BIN`.
- App project: `xcodegen generate`, then `xcodebuild -project MLXCreate.xcodeproj -scheme MLXCreate -configuration Debug -derivedDataPath build build`.
- The generated project and `build/` are ignored.
- Engine embedding runs as a post-compile script from `project.yml` through `scripts/embed-engine.sh` and `engine.lock`.
- Engine contract suite: `python3 scripts/engine-contract/run_contract.py --models DIR --loras DIR [--write-lock]`. It needs real models and the pinned engine, so it is not part of `swift test` or CI.
- Engine lock check: `sh scripts/engine-contract/check_lock.sh engine.lock`.
- GUI smoke: `python3 scripts/gui-smoke/run_smoke.py --models DIR --model-id ORG/NAME`. See `scripts/gui-smoke/README.md` before changing it.
- Real-engine Chat session tests use `Tests/MCAppTests/ChatRealEngineSessionTests.swift` and the environment variables documented there.
- `-MLXCAgentModelID ORG/NAME` is a debug-only launch argument that makes the named agent model resolve as installed when the engine lists it.
- Tests that drive `AppModel` must `await model.start()` before `refreshModels()`.
- Before `EngineStubProtocol.finishHeld`, call `harness.engineHasReceived(path, count:)`; releasing before the request arrives finds nothing held.
- After waiting on the store, wait on the model projection too, because it lands later.
- Put test deadlines on `SuspendingClock`, never `Date()` or `ContinuousClock`.
- `swift test` normally takes about 40 seconds on the development machine. Past two minutes, stop the test helpers and bisect with `--filter`.
- The community Settings language-model picker writes `localLanguageModelID`; `none` means off, while an absent key means automatic.
- The app is single-instance through `Engine/app.lock`. SIGTERM can leave the engine child running, so check `pgrep mlx-serve` after a manual quit. Match a process by the app home path in its arguments before stopping it, never by process name alone.

## Verification

- Smoke-test user-visible generation changes against the real engine using the smallest supported model, FLUX.2 klein 4-bit at about 5 GB.
- Run the GUI smoke before a pull request that changes UI behavior. A UI change that passes `swift test` can still break the window.
- Ask before downloading large weights. Video models and 8-bit packs can be tens of GB.
- Engine version changes must pass the engine contract suite before `engine.lock` changes.
- Permanent tests cover behavior that matters to users: queue state transitions, seed policies, metadata round-trip, LoRA compatibility classification, and the LoRA folder scan.
- Do not write tests that pin wording or wiring without user-visible meaning.

## Repo hygiene

- `.env` can hold API keys for local tooling. Never print, log, or commit it.
- Keep `.gitignore` coverage for secrets, build output, local engines, reference downloads, and model weights.
- Update this file when a command, convention, or gotcha is established that the next agent would otherwise rediscover. Keep entries short and factual.

## CodeGraph

In a checkout indexed by CodeGraph (a `.codegraph/` directory exists at the repo root), use it before grep or manual file reading when you need to understand or locate code. The `codegraph_explore` tool or `codegraph explore` shell command returns relevant symbols and call paths. If there is no `.codegraph/` directory, skip CodeGraph entirely.
