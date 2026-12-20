# MLX Create — Community Edition

<p>
  <img src="App/Assets.xcassets/AppIcon.appiconset/icon_128x128.png" width="96" alt="MLX Create app icon">
</p>

**Your Mac. Your images.**

MLX Create is a native macOS app for local, safe-for-work image generation on Apple Silicon. It runs on MLX through a bundled [mlx-serve](https://github.com/ddalcu/mlx-serve) engine. There is no Python environment to manage, no Electron shell, and no cloud inference.

The Community Edition is built from source and uses model files you supply. It renders one image per request.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/screenshots/canvas-dark.webp">
  <source media="(prefers-color-scheme: light)" srcset="assets/screenshots/canvas-light.webp">
  <img src="assets/screenshots/canvas-light.webp" alt="MLX Create Canvas mode showing a generated coastal cliff road image with prompt, size, and LoRA controls on the left and recent generations on the right">
</picture>

## What you can do

- Chat with a local vision model to create and refine images.
- Work in Canvas with prompt, size, seed, and LoRA controls.
- Browse results in Gallery and organize them into Collections.
- Enhance a short prompt with a local language model.
- Reuse prompts and settings from earlier images.
- Drop a PNG back into the app and restore the generation data embedded in it.

<details>
<summary>More screenshots: Chat and Gallery</summary>

### Chat

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/screenshots/chat-dark.webp">
  <source media="(prefers-color-scheme: light)" srcset="assets/screenshots/chat-light.webp">
  <img src="assets/screenshots/chat-light.webp" alt="MLX Create Chat mode showing an evening harbor scene refined through a local vision-model conversation">
</picture>

### Gallery

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/screenshots/gallery-dark.webp">
  <source media="(prefers-color-scheme: light)" srcset="assets/screenshots/gallery-light.webp">
  <img src="assets/screenshots/gallery-light.webp" alt="MLX Create Gallery mode showing generated images in a justified day-grouped grid with search and filters">
</picture>

</details>

Prompts, generated images, file names, and library data stay on your Mac. MLX Create does not send them to an analytics service.

## Requirements

- Apple Silicon Mac
- macOS 26.2 or later
- 16 GB RAM or more
- Xcode 26.2 or later (tested with 26.2 and 27.3)
- XcodeGen 2.46 or later

## Build and run from source

```sh
brew install xcodegen
xcodegen generate
xcodebuild -project MLXCreate.xcodeproj -scheme MLXCreate \
  -configuration Release -derivedDataPath build build
open build/Build/Products/Release/mlx-create.app
```

The build downloads the pinned upstream `mlx-serve` release, verifies its SHA-256, and embeds it in the app bundle. Release builds are ad-hoc signed by default, so they run on the Mac that built them without an Apple Developer account.

To build with a signing identity instead, pass it to `xcodebuild`:

```sh
xcodebuild -project MLXCreate.xcodeproj -scheme MLXCreate \
  -configuration Release -derivedDataPath build \
  CODE_SIGN_IDENTITY="Developer ID Application" DEVELOPMENT_TEAM=<team-id> build
```

## Using your own models and LoRAs

MLX Create does not download model weights in the Community Edition. Put compatible files in these folders:

```text
~/Library/Application Support/mlx-create/Models/Weights/<org>/<model>
~/Library/Application Support/mlx-create/Models/LoRAs/
```

Supported image model families:

- FLUX.2 klein
- Qwen-Image 2.1 Turbo
- Krea 2 Turbo

Model weights must use `.safetensors` files. LoRAs can be anywhere under `Models/LoRAs/`; use the LoRA library's refresh action after adding files while the app is open.

Chat and Prompt Enhance also need a local language model under `Models/Weights/`. A model with the engine's `chat` capability can be selected in Settings ▸ Language for Enhance. Chat also requires the engine's `vision` capability.

## Looking for a ready-to-use app?

[Join the MLX Create Pro waitlist](https://fearless-holdings.github.io/mlx-create/) for a signed, notarized app with a curated model catalog, one-click installs, and batch generation.

## License and credits

MLX Create Community Edition is open source under [GPL-3.0-only](LICENSE). Third-party attributions are in [NOTICE](NOTICE).

- [Contributing](CONTRIBUTING.md)
- [Development guide](DEVELOPMENT.md)
- [Security policy](SECURITY.md)
- [Changelog](CHANGELOG.md)
- [mlx-serve upstream](https://github.com/ddalcu/mlx-serve)
