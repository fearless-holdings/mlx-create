# Development guide

This guide is for people building or modifying MLX Create Community Edition.

## Repository layout

- `App/`: app target assets, entry point, and generated-interface resources
- `Config/`: Info.plist and entitlements
- `Sources/MCEngine/`: engine process lifecycle and HTTP/SSE client
- `Sources/MCFamilies/`: model-family capabilities, size rules, and LoRA fingerprints
- `Sources/MCLibrary/`: SQLite persistence, library layout, thumbnails, and PNG metadata
- `Sources/MCGeneration/`: job planning, queue execution, cancellation, and rendering
- `Sources/MCEnhancer/`: local prompt-enhancement packs and streaming
- `Sources/MCAgent/`: Chat planning and vision-model messages
- `Sources/MCApp/`: SwiftUI/AppKit UI and the build-time extension seam
- `Tests/`: Swift Testing package tests
- `UITests/`: XCUITest flows used by the GUI smoke runner
- `scripts/`: engine embedding, contract-suite, icon, and smoke-test tooling

`Edition` and `AppExtensions` are the build-time extension seam. The community app uses the default empty extension set. Hooks are named for the capability they expose, and the core remains runnable without any extension implementation.

## Build the app

```sh
brew install xcodegen
xcodegen generate
xcodebuild -project MLXCreate.xcodeproj -scheme MLXCreate \
  -configuration Debug -derivedDataPath build build
open build/Build/Products/Debug/mlx-create.app
```

The generated `MLXCreate.xcodeproj` and `build/` directory are ignored. Release builds use ad-hoc signing unless `CODE_SIGN_IDENTITY` and `DEVELOPMENT_TEAM` are passed to `xcodebuild`.

The post-compile script `scripts/embed-engine.sh` reads `engine.lock`, downloads the pinned upstream archive when needed, verifies its SHA-256, validates the expected binaries and notices, rewrites library install names, signs the engine pieces to match the build, and embeds them in the app bundle.

## Run tests

```sh
swift test
```

The package tests use Swift Testing. `MLXC_ENGINE_BIN` enables tests that launch a real engine binary. Do not point it at a modified engine; the engine contract is for stock upstream releases.

Useful focused checks:

```sh
swift test --filter MCEngineTests
swift test --filter MCAppTests
```

Tests that drive `AppModel` must `await model.start()` before calling `refreshModels()`. Put test deadlines on `SuspendingClock`, not `Date()` or `ContinuousClock`; wall-clock deadlines can expire early when the machine wakes.

If `swift test` runs past about two minutes on a machine where it normally finishes in about 40 seconds, identify test helper processes that belong to this checkout before stopping them, then bisect with `--filter`:

```sh
ps -Aww -o pid=,command= | grep -E 'swiftpm-testing-helper|swift-test'
```

Kill only individual PIDs whose command paths belong to this checkout; a pattern-wide `pkill` can stop unrelated Swift test runs.

## Format and lint

The repository is formatted with swift-format using `.swift-format`:

```sh
git ls-files '*.swift' | xargs swift format format --in-place --configuration .swift-format
git ls-files '*.swift' | xargs swift format lint --strict --configuration .swift-format
```

The lint command must print nothing. CI runs the same check.

## Source file size budget

A pre-commit hook runs `scripts/check-file-size.mjs` through husky and lint-staged. It refuses a source file over 8,000 estimated tokens (bytes divided by four), unless the file was already over budget and did not grow. Split files by concept rather than compressing code to fit.

Run once after cloning to install the hook:

```sh
npm install
```

Useful commands:

```sh
node scripts/check-file-size.mjs --help
node scripts/check-file-size.mjs --all
```

## Engine lock and contract suite

`engine.lock` pins the upstream `mlx-serve` release by tag, commit, URL, SHA-256, payload layout, upstream Team ID, notices, and recorded contract-suite result. CI checks the recorded result with:

```sh
sh scripts/engine-contract/check_lock.sh engine.lock
```

The contract suite itself needs real model weights, a `MLXC_CONTRACT_LLM_ID` language-model id under the weights directory, and a free machine, so it is local-only rather than part of CI:

```sh
MLXC_CONTRACT_LLM_ID=<ORG/NAME> python3 scripts/engine-contract/run_contract.py --models <MODELS_DIR> --loras <LORAS_DIR> --write-lock
```

Without `--write-lock`, the runner performs a dry run and does not update `engine.lock`. See `scripts/engine-contract/README.md` for inputs, memory requirements, and failure meanings.

Run the suite before changing the pinned engine version. Never commit or vendor upstream source in this repository; engine changes belong upstream and are consumed through tagged releases.

## GUI smoke tests

The GUI smoke runner drives the real app through XCUITest in a throwaway home:

```sh
python3 scripts/gui-smoke/run_smoke.py --models <MODELS_DIR> --model-id <ORG/NAME>
```

Add `--agent-models <MODELS_DIR> --agent-model-id <ORG/NAME>` to include the Chat flow. The run needs a real model, a built app, a free machine, and macOS Developer Mode. Exit 2 means NOT RUN, not pass. Evidence is written under `build/gui-smoke/<timestamp>/`.

Run the smoke before a pull request that changes UI behavior. See `scripts/gui-smoke/README.md` for setup and process-safety rules.

## Process and library gotchas

- The app is single-instance through a lock in its application-support `Engine` directory.
- The engine child process runs with its own `HOME` under application support. It must not write to `~/.mlx-serve`.
- `Engine/.mlx-serve/models` is a symlink to the library's `Models/Weights` directory.
- Quitting the app with SIGTERM can leave an `mlx-serve` child process running. Check with `pgrep mlx-serve`.
- More than one checkout or task can run an engine. Before stopping a process, match the application-support home path in its arguments rather than matching the process name alone.
- The `.gitignore` rule for model weights is `/Models/`; a source directory named `Models/` elsewhere remains tracked.
- In the community Settings language picker, `none` means off, while an absent setting means automatic.

## Privacy and safety rules for changes

- Do not run inference in the app process. Generation and language-model work belong in the engine child process.
- Launch the engine only on `127.0.0.1`, with a random per-launch key passed through an environment variable and strict key enforcement enabled.
- Accept `.safetensors` weights only. Reject pickle-based formats such as `.ckpt`, `.pt`, and `.bin`.
- Do not send prompts, images, file names, or library contents to analytics or a server controlled by this project.
- Do not redistribute model weights.
- Keep user-facing errors actionable: say what the user can change, remove, or retry.
