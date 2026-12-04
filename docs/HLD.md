# mlx-create — High Level Design

| | |
|---|---|
| **Status** | Draft for review |
| **Date** | 2026-10-16 (strategy sweep 2026-10-21: D40, D41; Chat mode 2026-11-21: D54–D61; polish notch 3 2026-11-27: D62–D66; SFW open-core split 2026-12-02: D67, D68; community core and pro edition 2026-12-03: D69) |
| **Scope** | The community core (the public repository) in detail, with the extension points the pro edition implements (D69); later phases at architecture level. The pro edition's design is in mlx-create-pro: docs/HLD-pro.md |
| **Backend reference** | Upstream [ddalcu/mlx-serve](https://github.com/ddalcu/mlx-serve) (MIT). `src/…`, `app/…`, `docs/…` citations refer to commit `1c34059` |

---

## 1. Purpose

mlx-create is a native macOS app for local image and video generation on Apple Silicon, built as an SFW open-core product: the community edition is free to build from source and runs the user's own models, while the paid pro edition adds the signed binary, curated catalog and convenience features. Its mission is to make safe-for-work generation free and easy: generate on the Mac you already own with no subscriptions or per-image costs, and get good results without learning the stack, because the app makes the technical calls. It uses no Python, Electron or cloud. `STRATEGY.md` carries the product strategy (purpose, persona, metrics, tracks); this document follows it.

This document records the agreed product decisions, the system architecture, the split of work between the mlx-serve backend and the native app, the data model, and the phased roadmap. Implementation detail belongs in per-component LLDs; open items are listed in §15.

Since D69 the public core is a bare local studio: engine supervision, one-image generation, the queue, the library, gallery and collections, metadata and drop-to-restore, the family records, Chat and Enhance with a local language model, LoRA fit checks and a LoRA folder scan. Everything that curates, downloads, verifies, estimates or batches is the pro edition's, which adds it through neutral extension points in the core (§6, Extension points). This document describes the core and those extension points. Where a section names a pro feature it says so in one line and points at the pro edition's design (mlx-create-pro: docs/HLD-pro.md and docs/lld/), which is private.

## 2. Goals and non-goals

### Goals

- **G1:** Native macOS 26.2+ app whose main window has three view modes: Chat (the default, D54), Canvas (a three-panel generation workspace with prompt and settings, canvas with queue strip, and a gallery of finished images) and Gallery; Collections, with a per-collection gallery.
- **G2:** Text-to-image generation in v1. The app picks per-family defaults and shows only the controls a newcomer can use and the engine honours for the selected family (size, seed, negative prompt, LoRA stack; steps and CFG where the family supports them). There are no expert knobs (STRATEGY.md Boundaries).
- **G3:** A prompt **Enhance** button backed by a local LLM that knows how each model family wants to be prompted and what the active LoRAs need.
- **G4:** The app runs the models the user adds as folders in `Models/Weights/`, with per-family defaults from the bundled family records, so a newcomer has no setting to learn. Preselected models, recommendations tuned to the user's Mac and on-device calibration are the pro edition's (D69; mlx-create-pro: docs/HLD-pro.md).
- **G5:** LoRAs the user puts anywhere under `Models/LoRAs/` are found by a folder scan, checked for fit by their header and listed by file name (D69). A LoRA manager with import, rename and delete, and a browser and downloader for Civitai and CivArchive, are the pro edition's (D69; mlx-create-pro: docs/HLD-pro.md).
- **G6:** The app adds no prompt filter, output classifier or refusal path of its own (D67).
- **G7:** An architecture that already accommodates img2img/edit, inpaint, upscale and video, which ship in later phases.

### Non-goals (explicitly out of scope)

- SDXL / SD1.5 / Pony / Illustrious / Flux.1 / Chroma / Wan engines **for now**. v1 supports only families mlx-serve runs (D5); D41 lets quality and LoRA supply pick families later, including through a second engine.
- ControlNet and structural conditioning.
- Sampler and scheduler pickers. Each family uses curated defaults (D14).
- Tags, ratings, favorites and smart collections. Collections are the only organising unit (D10, D35).
- Mac App Store distribution, cloud generation, and model training.

## 3. Decision log

Settled during the design interview. Later documents cite these IDs.

Since D69 the core is the community edition. A row marked *(pro edition, D69; design in mlx-create-pro)* describes behaviour only the pro edition has; it stays here as history, and the pro edition's design is in mlx-create-pro: docs/HLD-pro.md. A row whose marker names a part, such as *(batch count: pro edition, D69; …)*, holds in the core except for that part. The row text itself is unchanged. Paths that rows cite and that moved to the private mlx-create-pro repository with D69 (so they resolve there, not here): mlx-create-pro: docs/lld/models.md, docs/lld/calibration.md, the Civitai, shelf and import sections of docs/lld/loras.md, the agent gate in docs/lld/agent.md §1 and the enhancer gate in docs/lld/enhancer.md; the plans for model install (2026-10-16-1710), Civitai browse and download (2026-10-19-1605), machine-fit recommendation (2026-10-21-1805), curated LoRA supply (2026-10-22-1149) and on-device calibration (2026-10-23-1600) under docs/plans/; docs/spikes/2026-11-21-agent-llm-matrix-spike.md; and the gate scripts scripts/agent-gate/, scripts/enhancer-gate/ and scripts/lora-gate/.

| ID | Decision | Rationale / consequence |
|---|---|---|
| D1 | **Commercial product**, direct distribution (Developer ID, notarized DMG) | Direct distribution keeps release control and supports Civitai downloads |
| D2 | ~~**Business model undecided**~~ **Superseded by D40** (one-time purchase). The pluggable `Entitlements` seam stays (amended by D68: the `Entitlements` seam is superseded by build-time edition composition) | Paywall boundaries can be added without architectural change |
| D3 | ~~**Neutral creative tool**~~ **Superseded by D67** | Lowers payment-processor and platform risk |
| D4 | **16 GB, any M-series** is the floor; **macOS 26.2+** | Matches mlx-serve's dev baseline (16 GB M4 mini) and the engine binary's 26.2 minimum (`build.zig:24-30`) |
| D5 | **Supported families only**: FLUX.2-klein, Krea-2, Qwen-Image 2.1 Turbo (D31; plain Qwen-Image 2.1 is not yet supported), Mage-Flow (image); LTX-Video, MiniMax-H3 (video). Holds for v1; **amended by D41** for later family choices | No new engine work. The browser filters to compatible LoRAs |
| D6 | **Pinned upstream mlx-serve release binary**, re-signed and bundled. No fork is carried; a GitHub fork exists only to stage upstream PRs | No Zig toolchain or rebase cost. Engine needs are upstreamed (§7.2); bundling a fork is the escape hatch if upstream rejects something v1 can't ship without |
| D7 | **Design for all modes, deliver in phases**; v1 is **text→image only** | Data model, queue and engine API are mode-agnostic from day one |
| D8 | **LoRAs only in v1**; fine-tune import and conversion come later | Avoids building a converter for v1 |
| D9 | *(the curated, app-managed model: pro edition, D69; design in mlx-create-pro)* Enhancer: **one curated LLM per RAM tier**, app-managed (amended by D36: one provisional model for every tier until the offline evaluation runs; amended by D67: the model is the stock vision pack named there) | Predictable quality |
| D10 | **Collections** (named Projects until D35): each image has exactly one home collection. Nothing else organises images | Simple mental model. A collection carries default model, settings and LoRAs, and a prompt history (D39) |
| D11 | Enhancer knowledge = **versioned prompt packs + LoRA-aware context** | Packs update without an app release. Trigger words and example prompts are woven in |
| D12 | PNG metadata: **A1111 `parameters` + mlx-create JSON** | Civitai and other tools interoperate. Dropping an image restores its settings |
| D13 | *(batch count and the increment seed policy: pro edition, D69; design in mlx-create-pro)* v1 power tools: **batch count + seed controls, persistent queue, live step previews** | X/Y plot, wildcards and styles are out of v1 |
| D14 | **No sampler picker**; curated per-family defaults | Distilled and turbo flow models degrade with off-schedule samplers |
| D15 | *(pro edition, D69; design in mlx-create-pro)* Civitai: **anonymous by default, optional API key** (Keychain, sent only to `civitai.com`), in the model browser and the LoRA library's Civitai tab (D34) (amended by D67: Civitai browse is SFW-only) | |
| D16 | *(pro edition, D69; design in mlx-create-pro)* Recommendations = **signed remote catalog + on-device calibration** (calibration part **superseded by D48**) | Real seconds-per-image estimates on every Mac |
| D17 | Storage is **fully separate** from other tools (own Application Support root, relocatable) | Achieved by launching the engine with `HOME` pointed at our root (§7.4); no engine change |
| D18 | ~~**Canvas-first** main window; the gallery is a separate mode~~ **Superseded by D33** for the layout. Gallery mode ships as a view mode of the main window (D52) | |
| D19 | *(Sparkle updates, which need released binaries: pro edition, D69; design in mlx-create-pro)* **Sparkle** updates + **opt-in anonymous analytics** | |
| D20 | *(pro edition, D69; design in mlx-create-pro)* Model licenses **shown, accepted on download**; defaults favour permissive licenses; we never redistribute weights | Some curated weights carry non-commercial licenses |
| D21 | Until the signed catalog exists (D16), a **bundled capability record per verified family** (`families.json`) drives the settings surface (§8.3–8.4) | Only families whose size grid, step default and guidance support were checked against the pinned engine source get a record; other installed models show as unavailable |
| D22 | A1111 `Model hash` is **omitted** until catalog identifiers exist (§8.9); the `mlx-create` chunk carries the engine model id and a `schema_version` | The hash is defined from catalog data that v1 t2i does not have yet |
| D23 | Seeds are app-resolved integers in **0..<2^32** and always sent explicitly (§8.1) | The engine reads `seed` as unsigned and defaults to 42 |
| D24 | The library records the **engine's actual output** (pixel size from the PNG, step count from the last progress event), not the request (§8.2, §8.9). A job with no progress event records its step count as **unknown** (stored as nil; the PNG `parameters` line omits `Steps:`), never the requested count | The engine rounds size to the family grid and may run the checkpoint's own step grid, so the requested count is not evidence of what ran |
| D25 | **FLUX.2 klein accepts multiples of 32 in [256, 1536]** at the pinned engine (upstream `clampFluxDim`, v26.10.2), not a fixed 1024². Krea keeps multiples of 16 in [256, 2048]. The UI reads each family's size grid from its capability record, never a per-family constant | The earlier "fixed 1024²" reading of FLUX was wrong. `families.json` carries the grid; the composer snaps to it |
| D26 | ~~**Krea-2 Turbo is listed in the catalog; the license is accepted at download, per license version.**~~ **Superseded by D67** | §4.2 requires "reasonable and appropriate Content Filter measures" and §2.3 permits commercial use only under USD 1M trailing twelve-month revenue. Listing the model behind an accept-at-download gate, rather than excluding it, keeps the family available and shows both terms before use |
| D27 | *(pro edition, D69; design in mlx-create-pro)* **The signed catalog is the trust root for model file contents.** Each catalog model pins a 40-hex Hugging Face commit and lists every file's path, size and SHA-256. Hugging Face is transport only. The app pins Ed25519 public keys; the loader takes the highest-sequence valid catalog, and a remote catalog never replaces a cache with a lower sequence. Installs stage in `Models/.partial/<install-id>/` and rename into `Weights/<org>/<repo>/` only after every file verifies. The `DOWNLOAD` table is dropped: resume sidecars and a staging manifest hold in-flight state. `INSTALLED_MODEL` gains a per-file manifest and a license version | The HF tree API gives SHA-256 only for LFS files, and the `X-Linked-Etag` header is unsigned and absent for small files, so only a signed per-file manifest covers every file. Sidecars and a manifest already carry in-flight state, so a table would duplicate them |
| D28 | **One app instance per user account.** A second launch activates the running window and exits. The running app holds `Engine/app.lock` (opened `O_CLOEXEC`, `flock` exclusive, non-blocking) for its whole life. The engine is reaped from the pid record only under that lock. The app sends the key only to a child whose `/health` is ok **and** whose pid, checked through libproc, listens on the chosen port; otherwise the launch fails and retries on a fresh port | Chosen over an ownership token in the pid record: simpler, and it also stops the shared library sweep race. Governs R12, R13 (KTD11, KTD12) |
| D29 | The library opens **off the main actor**, behind a loading view. A **user pause persists** across relaunch as a `UserDefaults` flag that Resume clears. The engine-failure hold pauses **in memory only** and writes nothing (KTD14) | Opening the library must not stall launch (R15). A paused queue must stay paused after the app is reopened (R14). An engine-failure hold is not user intent, so a healthy relaunch drains without a Resume press |
| D30 | *(pro edition, D69; design in mlx-create-pro)* **Network seams are injected protocols, so tests run without the network.** `ModelTransport` (MCModels), `CatalogTransport` (MCCatalog) and `HubClient` (MCCatalogTool) are injected and supply scripted responses, including interrupted transfers. `ModelDownloader` is an actor; its `ModelTransport` requirements are async where needed and `ModelInstaller` awaits them. The app supplies the URLSession-backed implementations. These protocols join the seams this HLD names (`ModelSource`, `Entitlements`, `ModelFamily`) | Install and catalog tests need scripted replies and interrupted-transfer cases, which `URLProtocol` stubbing makes awkward and process-global. The seams are the ones AGENTS.md allows |
| D31 | **Qwen-Image 2.1 Turbo is its own family, told apart by a checkpoint trait rather than by architecture.** Plain and Turbo packs report the same engine architecture (`qwen_image21`), so the registry matches an installed model on architecture plus a required trait: a non-empty `sample_sigmas` list in the pack's `Weights/<model id>/model_index.json`. Only architectures that declare a trait are probed. A family may declare its steps fixed (`stepsAreFixed`, §8.3): the checkpoint sets the step grid, so the app sends no `steps`, shows the fixed count read-only, and records the engine's actual total (D24). The Turbo pack is under the Qwen Research License, which allows research and evaluation only; the license sheet states that at download and the user accepts it (D20, D26). A legal read is a release prerequisite, beside Krea's (amended by D67: the Turbo catalog listing and license clauses are superseded; the family and fixed-steps trait stay) | Engine metadata cannot tell the packs apart, and the engine ignores a requested step count when the checkpoint carries its own grid, so a stepper would mislead. The restriction is shown before download rather than hidden |
| D32 | *(the catalog `ram_gb` and fit band: pro edition, D69; design in mlx-create-pro)* **The engine always runs Qwen-Image's staged plan, so the catalog `ram_gb` for Qwen packs is the staged preflight need.** The app launches the engine with the fixed variable `MLX_SERVE_QWEN_IMAGE_LOW_MEMORY=1` (an upstream knob; the engine stays stock). Turbo's `ram_gb` is 14.3: the staged peak (11.81 GiB, which includes the edit-tower transient) plus the engine's load headroom, `min(peak/8, 6 GiB) + 1 GiB`. Turbo 4-bit therefore does not run on a 16 GB Mac (usable working set ≈11.9 GB): the browser shows `exceeds` there, and §8.5 lists it from the 24 GB tier. The cost is that the text encoder reloads for each request on large Macs | Without the variable the engine stages only when the working set is below ≈18.4 GiB, so the need would be ≈18.8 GB on larger Macs and one catalog scalar could not describe both. Pinning the staged plan keeps the fit band truthful on every tier |
| D33 | *(the batch control: pro edition, D69; design in mlx-create-pro)* **Three-panel main window** supersedes the layout half of D18 (the canvas-first stack with a shared filmstrip and a ⚙ settings popover). Left: generation, with a multi-line prompt, Enhance beside it, inline settings, and the batch and Generate controls at the bottom. Middle: the canvas, with the queue strip under it (jobs only). Right: the gallery of finished images, paged, always visible. | Requested by the user. A multi-line prompt and inline settings need room that a popover and a shared strip cannot give, and mixing queue placeholders into the gallery forces every render to filter one array. The LoRA stack is an inline section. The full-window Gallery mode and the ⌘1/⌘2 switch are settled by D52. The grid's layout is D64. Plan: `docs/plans/2026-10-19-1105-feat-three-panel-main-layout-plan.md` |
| D34 | *(pro edition, D69, for content-addressed import, the Civitai tab and `lora_source`; the core keeps the `lora` table, fit and the folder scan; design in mlx-create-pro)* **LoRAs live in their own `lora` table (migration `v4-lora`), with files at `Models/LoRAs/<family>/<sha10>-<slug>.safetensors` and no JSON sidecar.** Fit is per family, decided by tensor-key and shape fingerprints (§8.6); a family without a fingerprint offers no LoRA control. Civitai LoRA browse and download is in scope, through a Civitai tab in the LoRA library sheet (§10), with source metadata in `lora_source` (migration `v5-lora-source`). CivArchive, fetch by link or hash, and update checks stay deferred. (amended by D67: the Civitai tab is SFW-only) | `installed_model` is checkpoint-shaped (repo, revision, catalog sequence, license) and does not fit LoRAs. The database is the record, and paths stay relative to the Models root so the relocatable root (D17) keeps working. Amends §9 |
| D35 | **Projects are renamed Collections, and made real.** Migration `v6-collection` renames table `project` to `collection`, `project_id` to `collection_id` on `job` and `image`, adds a nullable `defaults` JSON column and drops `default_model_id`. The on-disk folder `Projects/` becomes `Collections/`, reconciled per file at open. A collection can be created, renamed, switched and deleted; an image can be moved to another collection. A move changes only `collection_id`, never the file. **Delete is allowed only for a non-default collection with no images and no queued, running or paused jobs.** Defaults (model, size, steps, guidance, negative prompt, LoRA stack) are saved explicitly from the composer and applied on switch. A cover picker and an All-collections gallery stay deferred; prompt history is D39 | "Project" read as a document or a job, and this unit is a gallery of images. Refusing to delete a non-empty collection avoids a cascade delete of images and needs no move-on-delete flow. Amends D10, §8.9, §9 and the on-disk layout |
| D36 | **One provisional enhancer LLM serves every memory tier until the offline evaluation runs.** This narrows D9's one-model-per-tier rule; open question 3 still selects the per-tier models. Prompt packs ship bundled in the app; signed remote pack updates (D11) are deferred. The enhancer call is plain-text streamed chat with no JSON schema, so engine speculative decoding stays on. Enhance runs after the running generation and ahead of queued jobs. The model must be an MLX-native `.safetensors` model run by the engine and pass the timing bar (first text about 3 s, finish about 10 s on a 16 GB-class configuration, measured with 16 GB residency reproduced) before it ships. Plan: `docs/plans/2026-10-20-1608-feat-prompt-enhancer-plan.md`. (amended by D67: the stock vision pack named there serves Enhance) | Keeps the first enhancer shippable while the evaluation is pending, under the timing bar the user set |
| D37 | **Gallery actions and filters.** The gallery has multi-select (⌘/⇧-click, separate from the image shown in the canvas). Delete moves the PNG and thumbnail to the Trash and removes the row, asks no confirmation and has no in-app undo; it skips images whose job is queued, running or paused, because the executor finishes a job by counting its saved images. Reveal in Finder, Export and Move to Collection act on the selection. **Export always keeps the prompt and settings metadata**: it is a byte copy, with no strip option and no privacy setting, which reverses the earlier "export with or without metadata" wording of §8.9. A search box matches prompt text (FTS5) and filters narrow by model (any of) and LoRA (all of), within the current collection; the option lists narrow with the other active criteria. Migration `v7-gallery-filters` adds `image.model_id`, `image_lora` and the prompt index. Plan: `docs/plans/2026-10-21-1154-feat-gallery-actions-plan.md` | Deleting or exporting dozens of images one at a time was the pain. Metadata in an export rarely hurts, and dropping the setting avoids the first Settings window. Filters read indexed columns rather than the settings JSON, so they stay fast across paging. Amends D10 (no tags or ratings stays), §8.9 |
| D38 | **Drop-to-restore.** Dropping an image file on the canvas reads its generation data (the `mlx-create` chunk first, then A1111 `parameters`, then the EXIF `UserComment` of JPEG and WebP) and fills the composer. The image's model counts as installed only when exactly one selectable model matches its `Model:` value by id or by case-insensitive last path component of the id (D22: there is no model hash). **Installed:** every setting applies as stated, including steps, CFG and the LoRA stack, with the family winning where it cannot honour a value. **Not installed:** a warning on the canvas names the model, and only prompt, negative prompt, seed and aspect ratio apply; the selected model, steps, CFG and LoRA stack stay. A seed outside 0..<2^32 is not applied (D23). `<lora:…>` tags are stripped from the prompt. Foreign LoRAs match the library by AutoV2 prefix of the SHA-256. A drop overwrites the composer without asking. Gallery Reuse settings is unchanged. ComfyUI graphs, downloads of missing models or LoRAs, and hash lookup on Civitai or CivArchive are deferred. Plan: `docs/plans/2026-10-21-1545-feat-drop-to-restore-plan.md` | Civitai images mostly come from SDXL-class checkpoints this app cannot run, so foreign steps and CFG would mislead a turbo model. Restoring prompt, seed and aspect keeps the useful part. A wrong silent model match would apply foreign settings to the wrong model, so ambiguity means not installed. Amends §8.9 |
| D39 | **Composer prompt history.** Each collection keeps the prompts of the jobs queued in it, in table `prompt_history` (migration `v8-prompt-history`; `collection_id` cascades on collection delete). A row holds the prompt and negative prompt exactly as sent to the engine, so an accepted Enhance result is recorded as the enhanced text, and a missing negative prompt is stored as empty. The row is written inside `enqueueJob`'s transaction, so a queued job always has an entry and a rejected job has none. A repeat of the same prompt and negative prompt replaces the old row and so moves to the top; a collection keeps its newest 100. Deleting or failing images and jobs does not remove entries. A clock button beside Enhance opens a popover with a type-to-filter list of the current collection's entries; picking one fills the prompt and negative prompt only and clears the Enhance provenance. Model, size, steps, CFG, seed and LoRAs stay (gallery Reuse settings restores those). Existing jobs are not backfilled. An All-collections list, pin, edit, per-entry delete and clear-all are deferred. Plan: `docs/plans/2026-10-21-1712-feat-prompt-history-plan.md` | Gallery search only finds prompts that produced an image; a cancelled or failed job's prompt was unrecoverable, and recall meant leaving the composer. Recording at queue time covers every job; one transaction keeps history and queue consistent. Amends D10, D35, §8.9, §9 |
| D40 | **One-time purchase.** The user pays once for the app; generation never costs per image or per month. No subscription and no usage-metered tier. Supersedes D2's open business model; the `Entitlements` seam stays as the mechanism for the license check and any unlock boundaries (amended by D68: the one-time purchase applies to the pro edition binary; no runtime unlock seam is built) | STRATEGY.md: "free" means no recurring cost once the app is bought. Resolves the subscription/freemium half of §15 Q4; the license provider and any trial or unlock boundary stay open |
| D41 | **Families are chosen by quality and LoRA supply within the supported set; the engine is a means, not a constraint.** A family outside mlx-serve (e.g. SDXL/Pony) may be added through a second bundled engine. This is a principle with no scheduled work: adding an engine needs its own decision entry first, and keeps the rules that hold for mlx-serve (separate child process, loopback-only with a per-launch key, stock upstream, own `HOME`, `.safetensors` only, no inference in the app process). mlx-serve stays stock upstream (D6) (amended by D67: every family choice is also constrained by SFW positioning and licensable curation) | Thin LoRA supply for the supported families is the top product risk (§14). Amends D5 and the non-goal on other engines; `AGENTS.md` non-negotiables state the inherited rules for any added engine |
| D42 | *(pro edition, D69; design in mlx-create-pro)* **Machine-fit recommendation ranks by the signed catalog.** A catalog model may carry an optional positive-integer `recommend_rank`, lowest first, written only when set; `schema_version` stays 1. The Recommender picks the best-ranked model that is comfortable (FitBand) and actionable: not installed, not an unverified local folder, and an installs coordinator is present. Unranked models are never recommended. KD1 (user-directed assumption): accepting the app's terms at install is taken to cover each model's license, so the recommendation grants no license; Qwen-Image 2.1 Turbo's research-only license still needs a separate commercial grant from Hangzhou Tongyi Laboratory, and that legal read stays a release prerequisite (§14). KD2: the per-download license sheet (D20) stays and is shown before any recommended install (amended by D68: pro edition only, because recommendations need a catalog) | Rank in the signed catalog changes the pick without an app release, and keeps Krea's revenue-capped license from winning on size alone. The seed-tier table (§8.5) is guidance, not the rule. Plan: `docs/plans/2026-10-21-1805-feat-machine-fit-model-recommendation-plan.md` |
| D43 | *(pro edition, D69; design in mlx-create-pro)* **A curated LoRA shelf attaches to the generation stack.** Per family, the signed catalog's `lora_shelf` array lists vouched LoRAs, one per role, shown in the Recommended tab (the shelf) of the LoRA library. Picking one runs the license sheet, downloads, and adds it to the stack at its tested scale. This reverses D34's "a finished download goes to the library only" for shelf items; Civitai downloads kept that rule until D51 reversed it for them too. A role with no passing candidate stays empty. Nothing ships without the author's recorded approval (amended by D67: the shelf is SFW-only; by D68: catalog editions only) | The shelf exists so a first-time user needs no LoRA knowledge (STRATEGY.md: the expertise is baked in). Plan: `docs/plans/2026-10-22-1149-feat-curated-lora-supply-plan.md` |
| D44 | ~~**A hidden LoRA row is applied automatically at the engine-call boundary.**~~ **Superseded by D67** | Hidden application made provenance and metadata unsafe; user-selected rows are the only LoRAs sent |
| D45 | ~~**Licenses for hidden LoRAs are disclosed outside the stack and library.**~~ **Superseded by D67** | Licenses remain shown and accepted before download (D20) |
| D46 | ~~**Public wording for the retired hidden-LoRA feature.**~~ **Superseded by D67** | Feature and wording removed |
| D47 | ~~**A Civitai mirror host and `civitai.com` are one source.**~~ **Superseded by D67** | Only `civitai.com` is treated as the Civitai API host, keeping the key rule simple |
| D48 | *(pro edition, D69; design in mlx-create-pro)* **Calibration is one reference timing per model, measured on one Mac, and runs on an empty engine behind the queue.** Supersedes the calibration part of D16 and these §8.5 clauses: reference timings per chip class, the onboarding calibration run, and the recommender's latency clause. (a) A signed catalog model may carry an optional `reference_timing {width, height, steps, seconds}` on image models, written only when set; `schema_version` stays 1 (`docs/lld/models.md` §2). (b) Calibration is a step of the executor's drain, not a job. It runs when no generation is queued and no Enhance lease is held. A paused queue that holds nothing does not hold it, and downloads and installs do not hold it. It repeats for each bundled engine version and has no user control. (c) The Recommender's pick rule is unchanged (D42), so the "meets the tier latency target" clause is removed. | One reference per model keeps the signed catalog small. Calibration on an empty engine is the only way to get a comparable number, because the user's own queue or Enhance load would skew it. The measurement and its limits are in `docs/lld/calibration.md`. |
| D49 | **The engine contract suite runs locally against real models, and its result is recorded in `engine.lock` and checked by CI.** It is a Swift Testing target, `MCEngineContractTests`, that launches the engine under test exactly as the app does and goes through the app's own `EngineClient`, with raw HTTP only for what the client cannot express. It runs on a Mac that has the shipped families, the enhancer and curated LoRAs installed, gated by `MLXC_ENGINE_BIN` and `MLXC_CONTRACT_MODEL_DIR`, so it is not part of the default `swift test` and not part of CI. A run writes a result only when every declared probe ran and passed; a skipped, partial or memory-refused run records no `pass`. `engine.lock`'s `contract_suite` is `{result, run_at, version, probes}`, and CI fails any change where `result` is not `pass` or `version` differs from the lock's `version`. Amends §7.3's "tiny fixture models". Design: `docs/lld/engine-contract.md` | No fixture model small enough to commit exists (the engine needs real architecture weights), and the only workflow is lint, which cannot hold the weights. Local runs on real models are the only check that proves what users get; the CI record check stops a version edit from carrying a stale `pass` |
| D50 | **The GUI smoke suite is a local UI test target that drives the real app against the real engine, and is not part of CI or the default `swift test`.** A UI test bundle, `MLXCreateUITests`, launches the Debug build in a throwaway home with one small installed model linked in, and drives two flows with real input: generate one image, then use the gallery and restore (Reuse prompt, Reuse all settings) on that image. One runner, `scripts/gui-smoke/run_smoke.py`, owns preflight (it refuses while mlx-create is running, with no model configured, or with Developer Mode off), the throwaway home, cleanup by home path and screenshot export. A blocked test runner stops the work and returns to the developer; no coordinate-click driver is the fallback. Out of scope for this decision: CI execution, first-launch and empty state, panels and sheets, drop-to-restore. Design: `docs/lld/gui-smoke.md`; plan: `docs/plans/2026-10-30-1108-feat-automated-gui-smoke-tests-plan.md` | `swift test` drives `AppModel` against a stub engine and never renders SwiftUI or sends a click, so a window that fails to render or a generation that never reaches the gallery goes unseen until someone looks. XCUITest is the only option with real input events and code-level assertions. It needs real weights and a free machine, which no CI runner has |
| D51 | *(pro edition, D69; design in mlx-create-pro)* **A finished Civitai download goes on the generation stack** when it fits the selected model's family and the stack has room (the per-request cap, D44). Otherwise it goes to the library only, as before. The row's action reads "Download and Add". This reverses the D34 amendment's "a finished download goes to the library only" for Browse downloads, as D43 did for shelf items. Approved 2026-11-05 (amended by D67/D68: only user-visible LoRAs count, within the edition cap) | The user downloads a LoRA to use it now; making them find it again in another tab adds clicks and a rule to learn (design audit S08) |
| D52 | **Gallery mode ships as a view mode of the main window.** View ▸ Canvas (⌘1) shows the three panels (D33); View ▸ Gallery (⌘2) shows the gallery alone at full width, with the same search, filters and actions. Return or "Open in Canvas" returns to Canvas with that image selected. The mode is stored in `UserDefaults` (`mainWindowMode`). No separate window. Resolves the open question in D33 and §10. Approved 2026-11-05 | Browsing a growing library in a 260 pt strip is slow; a mode keeps the three-panel layout as the default while giving the grid the window when the user asks (design audit S09) |
| D53 | **mlx-create is open source under GPL-3.0-only, with copyright held by Fearless Holdings. Revenue comes from selling signed, notarized builds with updates as a one-time purchase (D40), unlocked through the `Entitlements` seam.** Anyone may build from source. For now, outside contributions aren't accepted (`CONTRIBUTING.md`); if that changes, a contributor licence agreement comes first. (amended by D68: sold as the pro edition) | The project is committed to being open source. GPL keeps every fork open, so nobody can sell a closed clone. Sole copyright keeps dual licensing and closed premium parts possible later. GPL rules out the Mac App Store. MIT-licensed mlx-serve code is GPL-compatible, and its attribution stays in `NOTICE` |
| D54 | *(the Chat setup screen: pro edition, D69; design in mlx-create-pro)* **Chat mode is the default view mode of the main window, and it hides every generation control.** View ▸ Chat (⌘1) shows the current collection's gallery at full window width with a floating chat container over it: centred, about 700 pt wide, anchored to the bottom, always visible once Chat can be used (amended 2026-11-24: until the agent LLM is installed and listed by the engine, the window shows the Chat setup screen instead and no text box, D60). The container holds the text box and the last two messages; a chevron unfurls the history to two thirds of the window height. Clicking a gallery image shows it large in place of the grid, with the container still on top; closing it returns to the grid. Chat mode shows no prompt editor, settings, LoRA stack, queue strip or model chip. While an image renders, the agent's pending message shows a status line and a progress bar, and a placeholder tile with progress sits where the image will land; the finished image becomes the first, highlighted tile and does not open by itself (amended 2026-11-27 by D63: a single-image result opens large when nothing else is open). One exception (amended 2026-11-22): when the request was sent with an image shown large and that image is still shown when the result lands, the large view switches to the new image, so a refinement is seen where the user is looking. Canvas moves to ⌘2 and Gallery to ⌘3 (amends D52's shortcuts); `mainWindowMode` gains `chat`, which is also the value when none is stored. Amends G1, D33 (a placeholder tile appears in the gallery, in Chat mode only) and §10. Approved 2026-11-21 | STRATEGY.md's primary user has never run a model, and a settings panel is the first thing the three-panel layout shows them. Describing the picture is the one thing every user can do. The manual layouts stay one shortcut away for anyone who wants them |
| D55 | **One conversation per collection, kept on device.** Each collection has exactly one conversation, stored in `library.sqlite` (a new message table keyed by `collection_id`, cascading on collection delete) and restored on relaunch; switching collection switches conversation. A message is one of: user text, agent text, a question with suggested answers, a result (a reference to the job it queued), a download card (D60) or an error. The history is text only: a result reads as a sentence and carries no thumbnail, because the images are in the gallery behind it (amended 2026-11-27 by D62: a result shows its images as thumbnails). Clear Conversation deletes the messages and leaves every image. A message references jobs, not image files, so video results need no schema change (D7). Conversations never leave the device (§12). Approved 2026-11-21 (amended by D67: unknown stored message kinds are skipped) | A collection is already the unit a user thinks in (D10, D35), so a second list of chats would be one more thing to manage. Referencing jobs keeps the table mode-agnostic |
| D56 | *(curated shelf LoRAs and download proposals: pro edition, D69; design in mlx-create-pro)* **The agent is an LLM in the engine that drives the existing generation pipeline; it has no knob the manual UI lacks.** On each user message the app sends the agent LLM (D58) the recent conversation, the image the user means (D57), the installed image models with their family capability records, the LoRAs that fit each (installed and curated shelf, with roles, trigger words and tested scales) and the family prompt packs (D11). The reply is one plan: say something, ask one question, propose a download (D60), or generate with a model, prompt, size, seed choice, LoRAs with scales and an image count. The plan carries neither a negative prompt nor a step count (amended 2026-11-22): the family's defaults apply, and no shipped family takes a negative prompt. The app validates the plan through `GenerationComposer` and the family record, snaps or drops what a family cannot honour, and queues an ordinary job in the `JobQueue`, so images get the same metadata, library rows and timing as manual ones. Rules: (a) nothing technical appears in the chat, no model or LoRA name, prompt, seed or size, except on a download card where D20 requires the license; the settings stay readable in Canvas and Gallery modes. (b) The agent picks the best installed model for each request and accepts the reload that follows. (c) It makes one image by default and up to four when the user asks for options or the request is open. (d) It asks at most one question, with suggested answers to click, and only when a request gives it almost nothing; otherwise it generates. (e) It replies in the user's language and writes prompts in English. (f) While it works, Send becomes Stop (⌘.), which cancels the LLM reply or the running job; the user can type but not send. D14 and the no-expert-knobs boundary hold: the agent chooses among the values the capability records allow. The reply format (JSON schema, tool call or a line format) is set in the LLD from a check on the pinned engine; D36's plain-text rule binds the enhancer only. Approved 2026-11-21 (amended by D68: the image count is capped by the edition) | Routing every plan through the composer means the agent cannot send a request the app has not already proven against the engine, and a weak plan degrades to a valid job instead of an engine error. Hiding the settings is the point of the mode (STRATEGY.md, Expert in the box) |
| D57 | **A refinement is a new text-to-image generation.** "Zoom in on the face" or "remove the blue tint" makes a new image: the agent starts from the stored settings of the image the user means, rewrites the prompt and settings, and keeps the seed when the change is small. No pixel of the earlier image is reused, so the result can differ in more than what was asked, and the agent never says it edited an image. The image the user means is, in order: the image shown large, else a single image selected in the gallery, else the newest image the conversation made. The agent LLM is shown that image as well as its settings. The executor stays `t2i` only (D7). The engine's instruction edit (`mode:"edit"`, FLUX.2 klein and Qwen-Image 2.1; roadmap v1.x) becomes the refinement path when it ships, with its own decision. The user cannot attach a picture in this version. Approved 2026-11-21 | Chosen by the user over adding edit mode now: it ships without new engine surface. The cost is stated in the decision so the copy never promises an edit |
| D58 | *(the catalog listing, the agent gate and the per-tier spike: pro edition, D69; design in mlx-create-pro)* **The agent LLM is a vision-capable Gemma 4 run by the engine, listed in a catalog edition as kind `agent`.** It must be MLX `.safetensors` with its vision tower in the pack, show its license at download (D20), and pass the SFW agent gate (`docs/lld/agent.md` §1). The pack must be uniformly quantized: the pinned engine cannot run a Gemma 4 pack whose layers differ from its global group size. The per-tier matrix is the output of a parked spike, `docs/spikes/2026-11-21-agent-llm-matrix-spike.md`. Approved 2026-11-21 (amended by D67: the stock, non-modified clean Gemma pack named there supersedes the original provisional pick) | The agent has to see results to check them (D59) and to know which image a request is about (D57). Staying in the Gemma 4 family reuses the chat path and gate method |
| D59 | **The agent shows the image first and checks it afterwards.** A finished image appears at once. The agent LLM then looks at it against the request; if it clearly misses, the agent says what is off in one sentence and offers one button that runs the fix as an ordinary refinement (D57). It never retries silently and never holds an image back. Below 24 GiB the check swaps the image model out and the agent LLM in, as the Enhance lease does (§8.8), and the added seconds are accepted on every tier. Approved 2026-11-21 | A silent retry doubles the wait on a miss (10 to 30 s per image) and hides what the app is doing. Showing first keeps time to first image unchanged |
| D60 | *(pro edition, D69; design in mlx-create-pro)* **The agent proposes downloads on a card and never downloads on its own.** It may propose only signed-catalog image models that fit this Mac and curated shelf LoRAs (D43), never a Civitai search. The card shows name, size and license with one button; accepting records the license as any install does (D20) and the pending request runs when the download ends. Setup (amended 2026-11-24): while the agent LLM is not installed, Chat mode shows a dedicated setup screen instead of the conversation, with no text box: why the download is needed, its size, an approximate time at reference connection speeds, the commercial-use line from the catalog license, one primary Download action and a one-line acceptance of the license with a link to its full text (D20). The screen then shows the download's phase, bytes, live time left, Cancel, Resume and Retry, and finishes once the engine lists the model. It offers the agent LLM only: Chat is ready with the agent LLM alone, and the agent proposes an image model on a card for the first request that needs one, chosen for that request. The model and license specifics of installed models are in Settings ▸ Licenses. The greeting is posted when Chat first becomes ready on an empty conversation. Setup cards stored before this amendment are not shown. The enhancer is not offered in Chat mode. A shelf LoRA the agent installs goes to the library and is not put on the manual stack. Approved 2026-11-21 (amended by D68: pro edition only, because download proposals need a catalog) | D20 stands unchanged, and the first screen still has a single action (design audit S01). Curated items are the only ones the app can vouch for |
| D61 | ~~**A Chat-mode content notice tied to the retired opt-in.**~~ **Superseded by D67** | The feature was keyed to removed behavior and would have complicated the conversation UI |
| D62 | *(several images per result, the "+N" chip and the time-left ring: pro edition, D69; design in mlx-create-pro)* **A Chat result shows its images in the conversation.** A `.result` message shows the sentence and, under it, a row of its job's images as thumbnails at their own aspect ratio: at most four, then a "+N" chip that opens the fifth large. Each thumbnail is a button that opens the image large, exactly as a gallery click does (D54); its accessibility label is "Image N of M", never the prompt (D56a). While the job runs, every image it has not saved yet shows as a placeholder in the job's requested aspect ratio, with a slow shimmer and a ring that shows the time left from the estimate (D48), or step progress when there is no estimate; Reduce Motion gives a static tint. The gallery's placeholder tile (D54) uses the same placeholder. Real step previews replace the shimmer when upstream F1 lands. A deleted image drops out of the row; a result whose images are all gone shows the sentence only. The stored message still references the job, not image files, so the schema is unchanged and video results still work (D7). Amends D55 ("the history is text only"). Approved 2026-11-27 | The result is the product's peak moment, and in a text-only history it lands as a tile in the corner while the user is looking at the chat at the bottom (polish review W1, W2) |
| D63 | *(pro edition, D69, for the batch branch; the core keeps the single-image result opening large; design in mlx-create-pro)* **A single-image result opens large by itself.** When a turn's job asks for exactly one image and that image is saved while the window still shows the same collection's grid in Chat mode, with nothing open large, the large view opens on it. All of these must hold: the turn was sent this session (a job resumed after relaunch never opens), it was sent with nothing open large, and the user has not opened an image, changed mode or switched collection since. Keyboard focus stays in the chat input. A job that asked for a batch opens nothing, even when it saves only one image: the grid scrolls back to the top so the request's group is in view, and the newest image keeps its highlight. D54's refinement exception (a large view that still shows the request's source follows to the new image) stays. Amends D54 ("does not open by itself"). Approved 2026-11-27 | Users judge a result where they are looking. The conditions keep it from taking over a view the user moved on to |
| D64 | *(pro edition, D69, for request groups; the core keeps the justified grid and day sections; design in mlx-create-pro)* **The gallery keeps aspect ratios and groups by day and request.** In every mode the grid is a justified layout: rows of images at their own aspect ratio, about 110 pt high in Canvas mode's column and 180 pt at full width, each row stretched to the width except the last. Ratios beyond 1:2.5 or 2.5:1 are laid out at the limit and cropped beyond it. Images stay newest first in day sections headed "Today", "Yesterday", the weekday within the last week, then the date. Inside a day, the images of one job that saved two or more form a group headed by its prompt on one line and its count; single images flow together without a header. Chat mode's placeholders lead the first section at their job's aspect ratio. ← and → move through the order; ↑ and ↓ move to the nearest image in the row above or below. Hover shows the prompt as a help tag and lifts the tile slightly, with no lift under Reduce Motion. The grid stays an `NSCollectionView` with a custom layout, so paging and 10k+ images still hold (§6). Amends D33's and D52's "scrolling grid" and design-audit spec S09. Approved 2026-11-27 | Square crops hide the 16:9 images the agent makes, and a request's four options read as four unrelated jobs (polish review W3) |
| D65 | *(pro edition, D69; design in mlx-create-pro)* **"Styles" is the user-facing name for LoRAs.** Every string a user can see or hear says "Style" or "Styles": the library sheet is "Styles", its menu item "Styles…", the composer section "Styles", "Add LoRA…" becomes "Add Style…", errors talk about a style that does not fit. Accessibility labels follow. The Civitai tab keeps the name Civitai. Code, logs, the HLD, LLDs, the catalog and file names keep "LoRA". Behaviour is unchanged; the wording of D34, D43 and D51 is amended. Approved in principle 2026-11-25, confirmed 2026-11-27 | "LoRA" is jargon to STRATEGY.md's primary user, who has never run a model (polish review W7) |
| D66 | *(pro edition, D69; design in mlx-create-pro)* **Catalog entries can carry a preview image, hosted with the catalog.** Models and `lora_shelf` entries gain an optional `preview_image`: an https URL, its SHA-256, width and height, inside the signed catalog. The images are hosted next to the catalog on our CDN; until hosting exists the field is absent and nothing is shown. The app fetches a preview only when a surface shows it, verifies the SHA-256 before use, caches it under `<AppSupport>/Cache/Previews/`, and sends no cookie, user content or identifier, so the request reveals no more than the daily catalog fetch. A missing or failed preview shows no picture and no error. Where previews exist: model browser rows and the shelf's rows show the image beside the name; the Chat setup screen (D60) and the empty Chat are preview surfaces: they fetch any missing previews under the rule above and show a slow mosaic once at least four verified previews are available, and nothing otherwise. Browser rows lead with a user-facing title (the product name for an image model, the role for the enhancer and agent: "Prompt enhancer", "Chat assistant") and the best-for line, with size, fit and licence on one detail line; the technical name stays on that line and in Settings ▸ Licenses. Previews exist only in an edition that supplies a catalog (D68); the community edition shows none. Approved 2026-11-27 | A list of sizes and licence names asks the user to know models already (polish review W4, W5). Hosting with the signed catalog keeps the pictures ours and verified, at no extra privacy cost |
| D67 | *(the catalog lineup, the Civitai tab and the agent gate: pro edition, D69; design in mlx-create-pro)* **MLX Create is SFW-curated in every edition.** The app, its catalog and its agent ship no adult-content features: no NSFW opt-in, no adult LoRAs, no always-on LoRAs and no adult notice in Chat. The Civitai tab requests only Civitai's safe results (`nsfw=false`), and also drops any listing Civitai flags and any preview above Civitai's lowest content level, so nothing is shown blurred or behind a reveal. Curated content is chosen for SFW use and a license we can sell and host: the image lineup is FLUX.2 klein 4B (Apache-2.0) with its curated realism LoRA; Krea 2 Turbo (its §4.2 content-filter clause and revenue cap) and Qwen-Image 2.1 Turbo (research-only license) are no longer listed, and both families stay supported for models the user adds. The agent LLM is a stock, non-abliterated Gemma 4 E4B vision pack, `mlx-community/gemma-4-e4b-it-4bit` at `475b9088` (uniform quantization, 4.79 GB engine preflight), which passed the SFW agent gate (`scripts/agent-gate/turns.json`, `docs/lld/agent.md` §1); it also serves Enhance, so the catalog lists no separate enhancer. The app adds no prompt filter, no output classifier and no refusal path of its own; what a model declines is that model's behaviour. Libraries written by earlier builds keep working: always-on rows (`lora.always_on_scale` set) stay in the database and on disk, are never listed and never sent to the engine, and stored chat messages of a kind the app no longer has are skipped when a conversation loads. Supersedes D3, D26, D44, D45, D46, D47 and D61; the NSFW clause of D15, the Turbo listing and license clauses of D31 (the family and its fixed-steps trait stay), D36's uncensored requirement and refusal bar, D43's NSFW gating, D58's abliterated requirement and provisional pick, and G6's wording; amends D34 (the Civitai tab is SFW-only), D51 and D55 (no adult-content notice message). The pre-split work is archived privately (`fearless-holdings/mlx-create-private`, tag `archive/pre-split-2026-12-02`). Approved 2026-12-02 | The product is monetized as an SFW open-core app (STRATEGY.md, D68). A curated, SFW, permissively licensed lineup is what can be sold, hosted and promoted without platform or payment-processor risk |
| D68 | *(its description of the community edition and the `catalog`/`maxBatchCount` members of `Edition` are superseded by D69)* **Open core: a free community edition built from source and a paid pro edition, composed at build time.** The public repo `mlx-create` (GPL-3.0-only, D53) is the core: every module, a community app target and the tools (`mc-catalog`, the gates, the contract suite). It ships no binaries, no releases, no catalog content and no production keys. The community edition runs the models the user puts in `Models/Weights/` (image models by family; a local language model the user chooses in Settings for Chat and Enhance) and makes one image per request. The private repo `mlx-create-pro` is the paid edition: it pins the core as a git submodule (`core/`), adds one module that supplies `Edition.pro` (the signed curated catalog with its pinned keys, batch generation, and later hosted or proxied model downloads through `ModelTransport`) and its own thin app target, and owns signing, notarization and distribution. The only seam is `Edition` (`MCApp`), passed to `AppModel.live(edition:)`: `catalog: CatalogConfiguration?` (nil means no catalog, so no one-click installs, no recommendations, no curated shelf and no catalog-driven Chat or Enhance setup) and `maxBatchCount` (1 in community). The paid binary is the entitlement: no license key or runtime unlock is built now, and D40's one-time purchase applies to the pro binary. Both editions keep the same bundle id, Application Support folder and keychain services, so moving from community to pro keeps the library. Fearless Holdings keeps sole copyright, which is what lets it ship the closed pro build on top of the GPL core; outside contributions still need a contributor licence agreement first (D53). Supersedes D2, D40's `Entitlements` seam and §8.10's Entitlements bullet; amends D53 (the sold build is the pro edition), D42 and D60 (pro edition only, as both need a catalog) and D56 (c) (the image count is capped by the edition). Approved 2026-12-02 | STRATEGY.md's editions table: free means build it yourself with your own models; the paid value is the signed binary, the curated catalog with one-click installs, recommendations for the Mac, hosted or optimized models, and extra features such as batch. Build-time composition keeps the paid parts out of the public repo without plugin loading. Anything gated only by a flag in public source can be flipped by someone who builds it, so paid value sits in content, keys, services and the pro module |
| D69 | **The community edition is a bare local studio; everything that curates, downloads, verifies, estimates or batches lives in the pro edition.** The public core holds engine supervision, one-image generation, the queue, the library, gallery and collections, metadata and drop-to-restore, the model family records (`MCFamilies`, `families.json`), Chat and Enhance with a local language model the user chooses, LoRA fit checks, and a set of neutral extension points the pro edition implements. It carries no catalog code (signed catalog, verification, recommender, memory-fit bands, preview images, `mc-catalog`), no install or download code (model installs, license screens and records, the Models window, Hugging Face and Civitai downloads), no curated LoRA shelf, no in-app LoRA import, rename or delete, no calibration or time estimates, no batch generation (a job makes exactly one image; the `increment` seed policy, the Images control, multi-image Chat plans, gallery request groups and the result strip's overflow chip are pro), and no "Styles" vocabulary (D65 is pro-only; the core says "LoRA"). Community users manage files themselves: image and language models are folders in `Models/Weights/`, and LoRAs are `.safetensors` files anywhere under `Models/LoRAs/`, which the app scans, classifies by header and lists by file name. Rows the scan creates are tagged, and the pro edition, which keeps import-only LoRA records, ignores them. A queued multi-image job that the pro edition left in a shared library fails in the community edition with a notice and keeps the images already made. Removing a model is a pro action; community users delete folders in Finder. Supersedes D68's description of the community edition; D15, D16, D20, D27, D42, D43, D48, D51, D60, D65 and D66 apply to the pro edition only, and the pro parts of D34, D63 and D64 (the core keeps the `lora` table and fit check, a single image opening large, and the justified grid with day sections). The design of the pro features moves to `mlx-create-pro`'s docs. Approved 2026-12-03 | STRATEGY.md's editions table applied to machinery as well as content: paid value sits in code the public repo does not carry. Code published before this decision stays available under GPL-3.0; only later work is private |

*(Pro edition, D69; design in mlx-create-pro: docs/lld/loras.md.)* **Amendment (2026-10-19, D34):** Civitai LoRA browsing and download move from "separate work" into scope. The browser is a tab in the LoRA library sheet, not a Models-window tab. A finished download goes to the library only and is not attached to the generation stack (superseded by D51 for the stack rule). Design and open items: `docs/lld/loras.md`, section "Civitai browse and download".

## 4. Constraints and assumptions

- **Hardware:** Apple Silicon M1–M5, 16 GB minimum. On a 16 GB Mac the Metal recommended working set is ≈11.9 GB (`src/server.zig:3593-3597`), so the image model and the enhancer LLM cannot always stay loaded together.
- **Backend behaviour** (verified in upstream mlx-serve at `1c34059`):
  - Media requests are synchronous, one generation at a time, with optional SSE (`src/gen_sse.zig:119`, progress/error events).
  - Closing the connection cancels the job (`src/gen.zig:2718`, `src/diffusion.zig:257`).
  - No batch `n` and no sampler field on the image path.
  - Step previews exist **only for video** (`src/gen.zig:3592-3603`). Image previews depend on upstream PR F1.
  - The image content filter has been removed (`CHANGELOG.md:436`; `--no-safety` is a no-op at `src/main.zig:746`).
  - LoRAs are applied at runtime and stack up to 8. They are named by absolute path, accepted only from loopback, and scales may be negative or above 1 (`src/gen.zig:5297-5345`, `src/lora.zig:1-40`).
- **Upstream velocity:** 663 commits in the last 3 months and CalVer `vYY.M.N` releases. We consume tagged releases only, bump deliberately, and gate each bump on API contract tests.
- **Upstream binary:** every release attaches `mlx-serve-bin-macos-arm64.tar.gz` (binary, dylibs, LICENSE, NOTICE), which upstream's own Homebrew formula pins by version and sha256 (`Formula/mlx-serve.rb:4-6`).
- **Video output:** the server returns raw `rgb8` frames plus `pcm_s16le`, and the client muxes them (`docs/api.md:66`).
- *(Pro edition, D69.)* **Civitai API:** public endpoints without auth. A bearer token unlocks gated content. Responses can be SFW-only in restricted regions regardless of the `nsfw` param ([developer.civitai.com reference](https://developer.civitai.com/site/reference/)).
- *(Pro edition, D69.)* **SFW-only Civitai browse:** the Civitai tab requests only safe results and drops flagged listings or previews above Civitai's lowest content level. There is no NSFW opt-in, blur or reveal (D67).

## 5. System context

```mermaid
flowchart LR
  user([User])
  subgraph mac["User's Mac"]
    app["mlx-create.app<br/>(SwiftUI/AppKit)"]
    engine["mlx-serve engine<br/>(pinned upstream binary, child process)"]
    disk[("App Support root<br/>Library, Models, Catalog")]
  end
  subgraph pro["Pro edition only (D69)"]
    civitai["Civitai API + CDN"]
    civarchive["CivArchive"]
    hf["Hugging Face<br/>(curated base weights)"]
    cdn["mlx-create CDN<br/>(signed catalog, previews, appcast)"]
  end
  analytics["Analytics<br/>(opt-in)"]

  user --> app
  app <-->|"HTTP + SSE on 127.0.0.1"| engine
  app <--> disk
  engine --> disk
  app --> civitai
  app --> civarchive
  app --> hf
  app --> cdn
  app -.-> analytics
```

All generation happens on the Mac. The community core makes no request to these services: the user places models and LoRAs as files, and prompt packs are bundled. The pro edition adds model and metadata downloads, Civitai, catalog and update fetches (mlx-create-pro: docs/HLD-pro.md). Analytics, when built, is opt-in in every edition (§8.10). Prompts and images never leave the machine.

## 6. Architecture overview

The app is a client of a private, localhost-only engine process. All inference stays in the engine. The core app owns product state: collections, the queue, metadata, the LoRA library (folder scan and fit), and enhancer and agent orchestration. An edition adds its features through `AppExtensions` (Extension points, below); the pro edition's catalog, downloads, licences, estimates and batch generation live there (D69).

```mermaid
flowchart TB
  subgraph UI["UI layer (SwiftUI + AppKit bridges)"]
    canvas["Canvas + queue strip"]
    prompt["Generation panel<br/>(prompt + inline settings)"]
    gallery["Gallery panel"]
    lorasheet["LoRA sheet<br/>(scanned LoRAs)"]
    settings["Settings<br/>(local language model)"]
    chat["Chat container"]
  end

  subgraph Domain["Domain services (Swift, @Observable, actors)"]
    composer["GenerationComposer"]
    queue["JobQueue + Executor<br/>(JobPlan: one image per job)"]
    enhancer["PromptEnhancer"]
    library["LibraryStore<br/>(+ LoRA folder scan)"]
    meta["MetadataCodec"]
    families["FamilyRegistry (MCFamilies)"]
    telemetry["Analytics (opt-in)"]
    agent["Agent (MCAgent)"]
  end

  ext["AppExtensions<br/>(edition hooks, D69; empty in community)"]

  subgraph Infra["Infrastructure"]
    supervisor["EngineSupervisor"]
    client["EngineClient (HTTP/SSE)"]
    db[("SQLite (GRDB)")]
    files[("Files: images, thumbs, weights, LoRAs")]
  end

  engine["Engine process<br/>(mlx-serve, pinned release)"]

  canvas & prompt --> composer --> queue
  prompt --> enhancer
  chat --> agent
  agent --> composer
  agent --> client
  agent --> families
  gallery --> library
  lorasheet --> library
  settings --> enhancer
  queue --> client
  enhancer --> client
  queue --> library --> db & files
  library --> meta
  library --> families
  composer --> families
  ext -.-> UI
  ext -.-> queue
  client --> supervisor --> engine
  client <-->|"127.0.0.1 + per-launch API key"| engine
```

### Technology choices

| Concern | Choice | Why |
|---|---|---|
| Language | Swift 6, strict concurrency | Native, matches mlx-serve's app code we reuse |
| UI | SwiftUI-first. AppKit bridges for the gallery grid (`NSCollectionView`) and the zoomable canvas | SwiftUI lazy grids struggle at 10k+ thumbnails |
| State | Observation (`@Observable`), actors for services | |
| Persistence | SQLite via GRDB, with migrations and FTS5 for prompt search | Explicit schema control, fast, debuggable; better fit than SwiftData for a queue + library |
| Image I/O | ImageIO (PNG chunk injection, HEIC thumbnails) | No re-encode when writing metadata |
| Video mux | AVFoundation `AVAssetWriter` (phase 3) | Reuse `VideoGenService.writeMP4` (`app/Sources/MLXServe/Services/VideoGenService.swift:1100`) |
| Updates | Sparkle 2, EdDSA-signed appcast | D19 |
| Signing | Developer ID + hardened runtime + notarization | D1 |
| Build | Xcode project (XcodeGen) with a build phase that fetches the pinned engine tarball (`engine.lock`), verifies its sha256, embeds and re-signs it | No Zig toolchain in our build or CI |

Swift package modules (core):

- `MCEngine`: supervisor and client
- `MCFamilies`: the family records (`families.json`), `FamilyRegistry`, size grids, `WeightFilePolicy`, the safetensors header reader and LoRA fit classification (`classifyLoRA`) (D69)
- `MCLibrary`: GRDB store with every migration (immutable, including the tables only the pro edition writes), metadata codec, LoRA rows including the folder scan's (`lora.origin`, D69)
- `MCGeneration`: job queue, executor, composer and the `JobPlan` seam (one image per job in community) (depends on `MCEngine`, `MCFamilies`, `MCLibrary`; keeps the store free of engine knowledge and the UI free of queue logic)
- `MCEnhancer`
- `MCAgent`: agent context, plan parsing and validation (depends on `MCEngine`, `MCFamilies`, `MCLibrary`, `MCGeneration`, `MCEnhancer`)
- `MCApp`: community UI, `Edition` and `AppExtensions`

Each module is testable without the UI.

The pro edition's modules live in mlx-create-pro (D69): `MCCatalog` (signed catalog, recommender, fit bands, preview images), `MCModels` (model installs, Hugging Face and Civitai downloads), `MCCatalogTool` (the `mc-catalog` executable) and the pro edition module that implements the hooks below.

### Extension points (D69)

The only seam between the editions is `Edition` (`MCApp`), passed to `AppModel.live(edition:)`. It carries one closure, `makeExtensions`, that builds an `AppExtensions` value from the core `AppModel`; `live(edition:)` installs it on the model before `start()`. `Edition.community` builds an empty one. Tests build `AppModel` directly and may set `extensions`.

`AppExtensions` (`@MainActor`, `Sources/MCApp/Extensions/AppExtensions.swift`) has four members: `models` (`ModelManagementHooks`), `loras` (`LoRAHooks`), `generation` (`GenerationHooks`) and `vocabulary` (`Vocabulary`). Every member defaults to nothing, which is the community behaviour: a nil hook or an empty list means the feature is absent. Each area's hook type lives in `Sources/MCApp/Extensions/<Area>Hooks.swift`; a non-UI hook lives in the lowest module that calls it: `JobPlan`, `IdleWork`, `RenderTiming` and `ExecutorHooks` in `MCGeneration` (`Sources/MCGeneration/JobPlan.swift`), `LoRAFolderOptions` in `MCLibrary` (`Sources/MCLibrary/LoRAFolderScan.swift`) and `LoRATerms` in `MCEngine` (`Sources/MCEngine/LoRATerms.swift`). The code is the reference for exact signatures; the table names every member.

| Area | Members | What an edition can add (the pro edition's use) |
|---|---|---|
| Model management (`models`, `ModelManagementHooks`) | `started`, `modelsRefreshed` | work in `AppModel.start()` once the queue and LoRA library are ready, before the engine starts, and in every `refreshModels()` once the engine's models are known (daily catalog refresh, Models window refresh) |
| | `modelsWindow` (`ModelsWindowHook`: `menuTitle`, `chipTitle`, `opened`, `content`) | the Image menu item, the model chip's last row and the sheet behind `AppModel.openModelsWindow()` (the Models window with installs, licences and Remove model) |
| | `modelTitle`, `modelDetail`, `modelWarning` (`ModelWarning`), `modelChipFooter` | the chip's per-model title, the line under its name, a warning triangle with help text, and a footer under the list (display name, best-for line and estimate, fit badge, install progress) |
| | `noModelsContent`, `noModelsReason`, `settingsTabs` (`SettingsTab`) | the canvas's no-models content and the Generate block reason when no model is installed, and extra Settings tabs (recommended install card, "Waiting for X to download", the Licenses tab) |
| | `enhancerStatus`, `agentStatus` (`LLMStatus`), `enhancerMissing` | the language model Enhance and Chat use before the local language model, and what Enhance does when it is not installed, through `AppModel.extensionSheet` (catalog enhancer and agent, the enhancer install sheet) |
| | `chatSetup`, `chatEmptyHeader`, `chatNotReadyText` (`ChatNotReadyReason`) | the Chat setup screen, the top of the empty-Chat starter ideas and the not-ready texts (catalog setup download, preview mosaic, download-wait copy) |
| | `agentModelOptions`, `agentLoRAOptions` (`AgentOptionsContext`), `agentProposal` (`AgentProposal`), `chatOfferMessage`, `reconcileChatMessages`, `resumeHeldChatRequests` | extra agent options, what a plan that names one of them records, the renderer for stored `download` messages, and the reconcile and replay steps around turns (catalog download offers, the curated shelf, download cards and held requests) |
| LoRAs (`loras`, `LoRAHooks`) | `folderOptions` (`LoRAFolderOptions`: `scansFolder`, `listsScannedLoRAs`) | whether the LoRA folder scan runs and whether rows it made are listed; `AppModel.start()` hands it to `LibraryStore.setLoRAFolderOptions(_:)` before the first scan (import-only records: both off) |
| | `sheetTabs` (`LoRASheetTab`, `LoRASheetContext`), `listTabPosition`, `listTabTitle`, `initialSheetTab` | tabs beside the LoRA sheet's list (Recommended and Civitai tabs, "Your Styles") |
| | `listToolbar`, `emptyState`, `rowAccessory`, `detail`, `listHeader`, `composerStatus`, `fileDrop`, `sheetClosed` | the list toolbar, the empty library, a row badge, the detail pane, progress above the list and in the composer, a file drop target on the composer and the sheet, and a close action (import, drag-drop, rename, trigger words, delete, "Just added", Civitai provenance) |
| | `examplePrompts` | example prompts per LoRA for Enhance (`lora_source` prompts) |
| Generation (`generation`, `GenerationHooks`) | `executor` (`ExecutorHooks`: `plan: any JobPlan`, `idleWork: (any IdleWork)?`, `renderFinished`) | how many images a job makes and the seed of each (`SingleImagePlan` in the core), engine work while the queue is idle, and a `RenderTiming` observer after each saved image; `AppModel.start()` installs it with `JobExecutor.setHooks(_:)` (multi-image plan with `increment` seeds, calibration, timing samples) |
| | `queueJob` (`QueueJobRequest`), `composerAccessory`, `extraSeedChoices` (`SeedChoiceOption`) | how the composer and Chat queue a job, a control above the block reason, and extra seed choices (batch count, the Images control, Increment) |
| | `composerEstimate`, `runningEstimate`, `modelEstimate` | the composer's estimate line, the running tile's estimate and a chip estimate line (time estimates) |
| | `maintenanceStatus` | the queue header text (and Chat's, without a detail) while idle work runs (`ExecutorEvent.maintenanceChanged`, `AppModel.isMaintaining`; "Measuring this Mac's speed…") |
| | `maintenanceDetail` | the longer Chat status sentence while idle work runs; absent, Chat shows `maintenanceStatus` |
| | `galleryGrouping` (`GalleryDay`, `GalleryRunSpec`, `GalleryGroupHeader`), `resultStripOverflow` (`ResultStripOverflow`), `queueJobDetail`, `handlesLanding`, `agentImageLimit` | gallery request groups, the result strip's overflow chip, the queue strip's job line, what happens when a Chat job lands, and the agent's image cap, 1 in the core (D64 groups, the "+N" chip, "n of m saved", scroll to top for several images, up to four images per Chat request) |
| Wording (`vocabulary`, `Vocabulary`) | `lora` (`LoRATerms`: `one`, `many`, `titleOne`, `titleMany`, `place`, `restoreAdvice`) | the user-facing words for LoRAs; `AppModel.loraTerms` reads them, `JobExecutor.setLoRATerms(_:)` hands them to job failures, and engine, library and `LoRAWordedError` messages take the same value (the pro edition says "Style", D65) |

Rules for the hooks: names are neutral (no "pro", "paid", "catalog", "Civitai", "Styles" or "batch" where a neutral word exists); hooks are optional closures or small protocols, and UI hooks return `AnyView`; the core holds no pro logic. The pro edition drives core services through narrow `public` members of `AppModel` (for example `store`, `client`, `composer`, `chat`, `libraryPaths`, `refreshModels()`, `refreshLoRALibrary()`, `kickIdleWork()` after its idle work's inputs change, and `requestGalleryScrollToTop()`), `GenerationComposer.request(for:)` with `LibraryStore.enqueueJob`, and the `ChatModel` edition API. It keeps its own store extensions (installed models, licence records, LoRA import, `lora_source`, timing tables) in its repository on top of `LibraryStore.readDatabase(_:)` and `writeDatabase(_:)` (`Sources/MCLibrary/LibraryStore+Database.swift`), which run on the store's actor, and applies `userLoRAFilter` to every user-facing LoRA query. Every table those extensions use is created by the core's migrations, which an edition never adds to. The pro side of each hook is described in mlx-create-pro: docs/HLD-pro.md.

## 7. Backend: pinned upstream mlx-serve

### 7.1 What we use unchanged

| Capability | mlx-serve surface | Evidence |
|---|---|---|
| Image generation | `POST /v1/images/generations`, `stream:true` → SSE `progress` + final base64 PNG | `docs/api.md:62`, `src/gen.zig:2355` |
| Image request fields | `prompt`, `negative_prompt`, `size`, `seed`, `steps` (≤100), `guidance_scale` (family-gated), `lora_paths[]`/`lora_scales[]`, `transparent` (Qwen), `mode`/`image`/`strength`/`ref_images` (phase 2) | `src/gen.zig:593-636, 2356-2420`; `ImageGenService.swift:196-243` |
| Video generation (phase 3) | `POST /v1/video/generations`, rgb8 frames + PCM, `preview` JPEGs on progress | `docs/api.md:66` |
| LLM for enhancer | `/v1/chat/completions`, streamed plain-text chat with no `response_format`, so speculative decoding stays on (D36) | `README.md:121` |
| LLM for the agent | `/v1/chat/completions` with `image_url` parts and `response_format` JSON schema, streamed (D56, D58) | `docs/api.md` at the pin; verified `docs/lld/agent.md` §1 |
| Model lifecycle | `POST /v1/load-model`, `/v1/unload-model`, `/v1/models/rescan`, `--model-dir` (repeatable), `--max-resident-mem auto`, `--max-resident-models`, LRU eviction, memory preflight | `docs/api.md:68-69`, `docs/cli.md:93-98` |
| Health | `GET /health` → `status:"ok"` | `ServerManager.swift:552-564` |
| Cancellation | Client disconnect cancels the denoise loop | `src/gen.zig:2718`, `src/flux.zig:2277` |
| LoRA key formats | diffusers, kohya (`lora_down/up`, `lora_unet_`), PEFT, BFL fused QKV | `src/lora.zig:3-91` |

### 7.2 Upstream requests

We carry no engine patches. Everything the app needs from the engine goes to ddalcu/mlx-serve as a PR, staged on our GitHub fork, and reaches the app only through a tagged upstream release. Anything that can live in the app stays in the app.

| ID | Change | Phase | Fallback until released upstream |
|---|---|---|---|
| F1 | **Image step previews.** Extend `sse.parsePreview` / `StreamCtx` preview to the image engines (FLUX.2, Krea-2, Qwen-Image, Mage-Flow), with a per-family latent→RGB fit (reusing `preview.zig`, `latent_rgb.zig`) | v1 | Step progress bar without preview frames. The client already handles preview events, so they light up on the engine bump that includes F1 (D13) |
| F3 | *(Optional)* `GET /v1/models/{id}/capabilities`: supported fields, size grid, step range, guidance support | v1.x | The bundled family records carry capabilities (§8.4) |
| F4 | Mask-based inpaint / outpaint for supported image families | Phase 4 | Feature waits |
| F5 | `mlx-serve convert`: single-file community fine-tune → MLX layout + 4/8-bit quantization | Phase 4 | Feature waits |
| F6 | Read per-layer quantization for Gemma 4's vision projection and per-layer embedding table, so mixed-quantization packs run | v1.x Only uniformly quantized packs are used (`docs/lld/agent.md` §1.1) |

(F2, a state-root override, was dropped: every engine path derives from `$HOME/.mlx-serve`, so §7.4 overrides `HOME` instead.)

**Escape hatch:** if upstream rejects a change v1 cannot ship without, we build and bundle our fork from source at that point. mlx-serve is MIT, so this stays available.

Non-changes: we use the stock binary with its chat, audio and 3D code. Unused surfaces stay dormant and unreachable from outside: we bind to loopback and require a key.

### 7.3 Pinning and bumps

- **Pin:** `engine.lock` in our repo records upstream version, tarball URL and sha256. A build phase downloads and verifies the tarball, embeds the binary and dylibs in `Contents/MacOS` / `Contents/Frameworks`, fixes install names, and re-signs everything with our Developer ID and hardened runtime for notarization.
- **Bump cadence:** deliberate, not per release. A bump PR updates `engine.lock` and runs the **engine contract suite** (a black-box test pack exercising every endpoint and field the app uses, run locally against real models, D49) against the downloaded binary. Green ships in the next app release; red keeps the previous pin.
- **Versioning:** the app bundles exactly one engine build. Engine updates ship only inside app updates through Sparkle; there is no independent engine updater.
- **Attribution:** the app's NOTICE carries mlx-serve's MIT license and the third-party notices shipped in the tarball (`LICENSE`, `LICENSE-APACHE-2.0`, `NOTICE`).
- **Source reference:** no copy of mlx-serve lives in our repo. Read it on GitHub at the pinned tag, or in a throwaway clone.

### 7.4 Engine supervision

`EngineSupervisor`, adapted from `ServerManager.swift`, launches the bundled binary as a child process with `HOME=<AppSupport>/Engine`:

```
HOME=<AppSupport>/Engine MLXC_ENGINE_KEY=<random per launch> \
mlx-serve --serve --host 127.0.0.1 --port <free ephemeral> \
  --api-key-env MLXC_ENGINE_KEY --api-key-strict --model-dir <Models>/Weights \
  --max-resident-mem auto --max-resident-models <tier> --log-level info
```

`--api-key-strict` is required: upstream exempts loopback callers from the key by default. `--api-key-env` keeps the key out of the world-readable argv. Details in `docs/lld/engine.md`.

- **State isolation:** logs, kv-cache, model settings, providers and LAN keys all resolve under `$HOME/.mlx-serve` (`src/cli.zig:207`, `src/main.zig:1136,1158`, `src/kv_disk_cache.zig:3577`, `src/model_settings.zig:222`, `src/server.zig:2157`), so they land in `Engine/.mlx-serve/`. Some media dependencies (e.g. LTX's text encoder, `src/gen.zig:5062`) are only looked up under `$HOME/.mlx-serve/models`, so that path is a symlink to `<Models>/Weights`, which the supervisor recreates at launch (the Models root is relocatable).

- **Readiness:** poll `/health` until `status:"ok"`.
- **Crash handling:** classify the log tail (reuse `summarizeCrash`, which already maps Metal OOM to a friendly message), mark the in-flight job failed and retryable, then restart with exponential backoff (max 3 attempts per 5 minutes, then surface the error).
- **Orphan cleanup:** a PID file under `Engine/` is checked at launch, and stale engine processes are terminated.
- **Shutdown:** terminate on `willTerminate`, with SIGKILL after a grace period.
- LAN sharing and discovery are never enabled.

## 8. App components

### 8.1 EngineClient

A typed async client: `generateImage(_:) -> AsyncThrowingStream<GenEvent>`, `chat(_:)`, `load/unload/rescan`. It speaks SSE (reusing `MediaSSE` from `Services/MediaGenProgress.swift:66`) and cancels by cancelling the Swift task, which closes the connection; the engine treats that as cancellation. It always sends an explicit `seed`, because the engine default is a constant 42.

### 8.2 Generation pipeline and queue

The **JobQueue** is app-owned and persisted in SQLite, so it survives relaunches. It runs one job at a time to match the engine.

- **Job** = one composed request. The executor asks the edition's `JobPlan` (`Sources/MCGeneration/JobPlan.swift`) how many images a job makes (`imageCount(for:)`, asked once before the job is claimed) and which seed each gets (`seed(for:index:using:)`, with `index` equal to the saved count so a resumed job continues), and sends one engine request per image (D69). The plan arrives in `ExecutorHooks.plan`, which an edition sets through `GenerationHooks.executor` and `AppModel.start()` installs with `JobExecutor.setHooks(_:)`. The community `SingleImagePlan` makes exactly one image per job, with the seed policy `random` or `fixed`; reusing an image's settings fills a fixed seed, and an old single-image `increment:N` row runs as seed N. `GenerationComposer.enqueue` still writes `batch_count` 1. Batch count and the `increment` policy are the pro edition's plan, which queues its jobs through `GenerationHooks.queueJob` (mlx-create-pro: docs/HLD-pro.md).
- A job that asks for several images, left in a shared library by the pro edition, fails in the community edition before any render (not retryable, `ExecutorError.unsupportedImageCount`) and keeps the images already made, with the notice (`SingleImagePlan.notice`) "This job asked for several pictures, which needs the paid edition. The pictures already made are in the gallery." (D69).
- The user can reorder, pause, cancel (current or queued), and retry failed jobs. The queue strip under the canvas shows one cell per job with live progress; an edition can add a job line there (`GenerationHooks.queueJobDetail`).
- **Idle work and render timing (D69):** the core has none. An edition can add an `IdleWork` (`ExecutorHooks.idleWork`) that the drain runs when the queue has nothing to claim, with the engine to itself; the executor reports it as `ExecutorEvent.maintenanceChanged(_:)`, `AppModel.isMaintaining` follows it, and the queue header shows the edition's `GenerationHooks.maintenanceStatus` text meanwhile (Chat shows `maintenanceDetail` when the edition sets one). `JobExecutor.kickIfIdleWorkDue()` runs on Enhance-lease release and after `refreshModels()`; an edition calls `AppModel.kickIdleWork()` when its work's inputs change. `ExecutorHooks.renderFinished` receives a `RenderTiming` after each saved image, before `.imageSaved` is sent. The pro edition's calibration and timing samples use these (mlx-create-pro: docs/lld/calibration.md).
- **Throughput rules:**
  - Keep the active image model resident across consecutive jobs.
  - Pre-warm with `/v1/load-model` when the user changes model in the generation panel.
  - Don't reorder the user's queue. The engine already reuses an identical LoRA stack between requests (`src/gen.zig:753-757`), so consecutive generations within a job pay the attach cost once.

```mermaid
sequenceDiagram
  participant U as User
  participant C as GenerationComposer
  participant Q as JobQueue
  participant E as EngineClient
  participant S as Engine
  participant M as MetadataCodec
  participant L as LibraryStore

  U->>C: Generate (prompt, settings, LoRAs)
  C->>C: Validate against FamilyRegistry capabilities
  C->>Q: enqueue Job (persisted)
  loop each image the JobPlan asks for (one in community)
    Q->>E: generateImage(request, seed_i, stream, preview)
    E->>S: POST /v1/images/generations (SSE)
    S-->>E: progress {step,total} (+ preview JPEG once F1 ships upstream)
    E-->>U: live preview + progress on canvas + queue strip
    S-->>E: complete (base64 PNG)
    E->>M: inject A1111 "parameters" + mlx-create JSON chunks
    M->>L: write file, HEIC thumbnail, Image row (FTS)
    L-->>U: result appears in canvas + gallery
  end
  Note over Q,S: Cancel = cancel task → connection closes → engine aborts denoise
```

### 8.3 Settings surface

Controls are driven by the family's capability record (§8.4), so the UI never shows a knob the engine would reject or ignore.

| Control | Shown when | Notes |
|---|---|---|
| Prompt, Enhance ✨ | always | |
| Negative prompt | family supports it | Shown inline, always visible when the family supports it |
| Size / aspect presets | always | The family size grid from its capability record (D25): FLUX.2 klein multiples of 32 in [256, 1536]; Krea multiples of 16 in [256, 2048] (`src/gen.zig:2366`) |
| Steps | always, unless the family's steps are fixed (D31) | Family default, quality presets (Fast / Balanced / Quality), max 100. A family with `stepsAreFixed` (Qwen-Image 2.1 Turbo, 8 steps) shows the fixed count read-only, sends no `steps`, and hides the stepper |
| CFG / guidance | family supports guidance (e.g. klein base, `supportsGuidance()`) | Hidden for distilled turbo models |
| Seed + policy | always | Random or fixed. Batch count and the Increment policy come from an edition's `GenerationHooks.composerAccessory` and `extraSeedChoices` (pro, D69) |
| LoRA stack (≤8) | family accepts LoRAs | Per-LoRA weight slider (−2…2 default, advanced range −20…20 per `src/gen.zig:5754`), trigger-word chips, enable toggle |
| Transparent background | Qwen-Image | `transparent:true` |
| Advanced | always | `cond_gain` / `cond_weights` where supported |

### 8.4 FamilyRegistry and capabilities

A `ModelFamily` record describes how to drive one architecture:

- `id` (e.g. `flux2-klein-4b`, `qwen-image-2.1`)
- `capabilities`: fields, size grid, step defaults and range, guidance, negative prompt, LoRA support, modes
- `loraFingerprints`: alternative layouts, each with key patterns, tensor shapes and block counts, used for compatibility checks
- The mapping from Civitai `baseModel` labels to families is the pro edition's data (D69; mlx-create-pro: docs/lld/loras.md); the core never reads it.
- `promptPackId`

The records are bundled in `families.json` in the `MCFamilies` module (D21, D69), so a capability correction ships with an app release; the core has no remote path for them. The family list is bounded by what the bundled engine implements. An installed model whose architecture (and trait, D31) matches no record shows as unavailable with the reason.

### 8.5 Catalog, Recommender and Calibrator (pro edition, D69)

Pro edition; design in mlx-create-pro: docs/HLD-pro.md (catalog, recommender, calibration), docs/lld/models.md and docs/lld/calibration.md. The community core has no catalog, recommender, fit bands, preview images, calibration or time estimates (D69). The model chip lists the models the engine reports, available or unavailable with the reason; the composer, the running job and the Chat placeholder show step progress only. An edition adds these through `ModelManagementHooks.modelTitle`, `modelDetail` and `modelWarning` (chip title, detail line, fit warning), `GenerationHooks.composerEstimate`, `runningEstimate` and `modelEstimate` (estimate texts), and `ExecutorHooks.idleWork` and `renderFinished` (measurement and timing samples) (§6, Extension points, §8.2). The core still detects the memory tier for residency (§11).

### 8.6 Local models and LoRAs

- **Models:** image models and local language models are folders the user puts under `Models/Weights/<org>/<model>/`. The engine lists them (`/v1/models`), and the app matches each image model to a family record by architecture, plus a checkpoint trait where the family declares one (D31); an unmatched model shows as unavailable with the reason. With no model, the empty states say "Add a model to start" and offer Show Models Folder. Removing a model means deleting its folder in Finder; the in-app remove action is pro (D69).
- **LoRA folder scan (D69):** LoRAs are `.safetensors` files anywhere under `Models/LoRAs/`. `LibraryStore.scanLoRAFolder(registry:)` (`Sources/MCLibrary/LoRAFolderScan.swift`) runs from `AppModel.refreshLoRALibrary()`, at start and on each LoRA refresh (no file watcher). It skips files any row already names, reads each new file's header, classifies it, hashes it and adds a `lora` row named after the file, tagged `origin = 'scan'` (migration `v15-lora-origin`, `LoRARecord.scanOrigin`); content an existing row already has adds nothing, and a hidden row is never un-hidden. A file that matches no family, duplicates a row or cannot be read is not listed and comes back as a `LoRAUnlistedFile` with its reason (`AppModel.loraUnlistedFiles`). Scan rows whose file is gone are removed on the next scan. `LoRAFolderOptions` (`scansFolder`, `listsScannedLoRAs`, both on in `.standard`) comes from `LoRAHooks.folderOptions` and is set with `LibraryStore.setLoRAFolderOptions(_:)` before the first scan; every user-facing LoRA query applies `userLoRAFilter`, which hides legacy always-on rows (D67) and, when `listsScannedLoRAs` is off, scan rows. The pro edition turns both off. Details: `docs/lld/loras.md`.
- **Compatibility check:** before a LoRA can be attached, the app reads the `.safetensors` header (JSON only, bounded read). It matches key names and tensor **shapes** against each family's fingerprint, so a klein-4B LoRA is distinguished from a klein-9B one, and the matched variant (`4b` or `9b`) is stored on the row. A LoRA whose variant differs from the selected model's is greyed out too; a model or LoRA without a variant is never gated on it. Incompatible LoRAs are greyed out for the current model. The engine's `LoraNoMatch` 400 stays the final authority.
- **Formats:** `.safetensors` only. Pickle formats (`.ckpt`, `.pt`, `.bin`) are rejected because they can execute code.
- **Operations:** the core has none beyond Show LoRAs Folder and Show Models Folder: no import, drag-drop, rename or delete. The only sweep, `LibraryStore.sweepPartials(under:)` at library open, removes `.partial` leftovers and never deletes a `.safetensors` file, in every edition (D69). Import, rename, delete with a "used by N images" hint, and the per-item inventory (source, licence and acceptance, previews) are pro, added through `LoRAHooks` (`listToolbar`, `fileDrop`, `detail`, `sheetTabs` and the rest, §6) (mlx-create-pro: docs/HLD-pro.md).
- **v1 checkpoints** are user-supplied in community. Community fine-tune checkpoints wait for F5 (phase 4).

### 8.7 Sources and ModelDownloader (pro edition, D69)

Pro edition; design in mlx-create-pro: docs/HLD-pro.md, docs/lld/models.md (Hugging Face installs) and docs/lld/loras.md (Civitai and shelf downloads). The community core downloads nothing: it has no Hugging Face, Civitai or CivArchive client, no downloader, no licence sheet and no Civitai key (D69). An edition adds sources through `ModelManagementHooks.modelsWindow` and the LoRA sheet hooks in `LoRAHooks` (`sheetTabs`, `listToolbar`, `fileDrop`) (§6, Extension points). The engine contract an install relies on, `POST /v1/models/rescan` after a new checkpoint or language model and no rescan for LoRAs, stays in §7.1.

### 8.8 PromptEnhancer

```mermaid
sequenceDiagram
  participant U as User
  participant P as PromptEnhancer
  participant K as Prompt pack (family)
  participant M as LoRA library
  participant E as Engine
  U->>P: Enhance (prompt, family, active LoRAs)
  P->>K: system prompt, rules, few-shot examples
  P->>M: trigger words + top example prompts for active LoRAs
  P->>E: ensure enhancer LLM loaded (tier policy)
  P->>E: /v1/chat/completions, stream, plain text (no json_schema; D36)
  E-->>P: streamed tokens
  P-->>U: result card (accept / revert / regenerate)
  P->>E: unload LLM on 16 GB tier, re-warm image model
```

**Prompt packs** are signed, versioned, per family, and stored under `Catalog/PromptPacks/`. Each pack contains:

- System prompt and style rules: natural-language density, length targets, negative-prompt support, text-rendering rules, aspect and composition hints.
- Few-shot examples.
- Edit-instruction and video variants for later phases.

The initial packs follow the structure of mlx-serve's `PromptRewriter.swift` (MIT): a system prompt plus examples per family. Upstream's file carries no QwenLM text and no license header, so the packs are written for this app, and mlx-serve is credited by name in `NOTICE`.

**LoRA-aware context:**

- Trigger words are required in the output. The app cleans the reply and re-inserts any that are missing (D36).
- Example prompts per active LoRA come from the edition's `LoRAHooks.examplePrompts` (none in the core, which knows only a LoRA's name and trigger words); the pro edition supplies up to 3 creator prompts from `lora_source` as style references.
- Total context is capped by the tier budget.

**Behaviour:**

- Thinking is disabled. The enhancer is never blocking: the user can keep editing, and the result is offered in a result card with Use This Prompt, Discard and Regenerate. After Use This Prompt, the replaced prompt stays visible read-only under the editor with a Restore button that puts it back, and the box goes once the prompt no longer shares a word of four letters or more with the accepted enhancement. There is no word-level diff.
- **Memory policy:** on the 16 GB tier the enhancer and image model are not co-resident. Enhance unloads the LLM afterwards and re-warms the diffusion model in the background, and the UI shows a one-time note about the reload. On 24 GB+ both stay resident under the engine's memory budget.
- **Model choice:** a local instruct model from a family the engine runs natively (Gemma / Qwen classes), which the user chooses in Settings (`localLanguageModelID`; automatic picks the first engine entry that lists `chat`, `none` turns the local fallback off). An edition can supply a curated model first through `ModelManagementHooks.enhancerStatus`, and handle a missing one through `enhancerMissing` (§6, Extension points); the pro edition does, with its catalog, install sheet, per-tier picks and enhancer gate (D36; mlx-create-pro: docs/lld/enhancer.md).

### 8.9 LibraryStore and MetadataCodec

- **Collections (D10, D35):** a collection has a name, defaults (model, settings, LoRA stack), a prompt history (D39) and, once built, a cover. Every image has exactly one home collection. "Move to Collection" reassigns it without moving the file. The collection switcher lives in the toolbar. A collection can be deleted only when it holds no images and no queued, running or paused jobs, and the default collection cannot be deleted.
- **Gallery mode:**
  - Grid of the current collection (an All-collections view is deferred), newest first, as justified rows in day sections (D64). Request groups for jobs that saved several images come from `GenerationHooks.galleryGrouping` (pro, D69); without it each day is one headerless flow.
  - FTS5 prompt search, plus model and LoRA filters (D37). No tags or ratings (D10).
  - Selection actions: multi-select, reuse settings (one image), move, export, reveal, delete (D37).
- **MetadataCodec (D12):**
  - **Write:** a PNG `tEXt` chunk `parameters` in A1111 format (prompt; `Negative prompt:`; `Steps, CFG scale, Seed, Size, Model, Model hash, Lora hashes`), plus an `iTXt` chunk `mlx-create` holding the full JSON request (family, engine version, LoRA SHA-256s and scales, enhancer provenance). Chunks are injected into the engine's PNG bytes without re-encoding. Model hash is omitted until catalog identifiers exist (D22), because MLX checkpoints are directories. LoRA hashes use the A1111 AutoV2 form (first 10 hex characters of the SHA-256).
  - **Read:** dropping an image onto the canvas follows D38: our JSON first, then A1111 `parameters`, then EXIF `UserComment`. Settings apply in full only when the image's model is installed; otherwise a warning shows and only prompt, negative prompt, seed and aspect ratio apply. Looking up unknown resources by hash on Civitai/CivArchive and offering a download is deferred.
  - Export is a byte copy that always keeps the metadata (D37).
- **Thumbnails:** HEIC at 512 px, generated on write.

### 8.10 Entitlements, updates, analytics

- **Edition (D68, D69):** `AppModel.live(edition:)` receives the build-time `Edition`, whose `makeExtensions` builds the `AppExtensions` (`models`, `loras`, `generation`, `vocabulary`) installed before `start()` (§6, Extension points). Community uses `.community`, which adds nothing: no catalog, one image per job (`SingleImagePlan`), the word "LoRA". The pro edition supplies its extensions, including its catalog and image cap, from the private repo. There is no runtime unlock or license-key seam in the core.
- **Updates (D19):** pro edition (D69): the community edition ships no binaries and so has no update feed; Sparkle and the daily signed catalog refresh are the pro edition's (mlx-create-pro: docs/HLD-pro.md). Prompt packs are bundled; signed remote pack updates are deferred (D36).
- **Analytics (D19):**
  - Opt-in at onboarding, off by default, anonymous, through a privacy-first vendor.
  - **Events:** launch, generation completed (family, steps, resolution bucket, duration, tier, chip class), enhancer used, download completed (family, source type; pro edition), errors by class.
  - **Strategy metrics (STRATEGY.md):** events must support time to first kept image (first launch, first image not deleted), failed generation rate (errors by class over completed jobs) and week-4 active generators. A "kept" image is one not deleted, since the app has no favorites (D10). Weekly new buyers comes from the license provider, not analytics.
  - **Never sent to our servers or analytics:** prompts, images, file names, Civitai item IDs or names, API keys. In the pro edition, Civitai itself receives the lookups and downloads the user makes (§12).
  - Crash diagnostics via MetricKit, uploaded only when the user opts in.

### 8.11 Agent (Chat mode)

The agent is a vision-capable LLM in the engine (D58) that plans each Chat-mode turn (D54–D56). One turn: the app builds the context, sends it to the LLM, reads a plan, validates it against the family records and enqueues an ordinary job through `GenerationComposer`, then — for a single-image result — looks at the image once more and reports only a clear miss (D59). Design: `docs/lld/agent.md`.

- **Plan actions:** say something, ask one question with suggested answers, or generate. The core offers only installed image models and the LoRAs the library lists. An edition can add model and LoRA options (`ModelManagementHooks.agentModelOptions`, `agentLoRAOptions`) and record a plan that picks one (`agentProposal`, rendered by `chatOfferMessage`); the pro edition turns such a plan into a download proposal (D60; mlx-create-pro: docs/lld/agent.md).
- **Rules:** D56 (a)–(f) hold unchanged — nothing technical in the chat; the best installed model per request; one image by default, up to the agent image cap `GenerationHooks.agentImageLimit` (1 in community, so a request for options gets one picture and the note "This edition makes one picture per request."); at most one question; the user's language for replies, English for prompts; Stop while the agent works.
- **Residency:** the chat calls run inside the executor's enhancer lease. Below 24 GiB the LLM swaps with the image model on every turn and check. At 24 GiB and above it stays resident; the engine refuses a media load rather than evicting it (HTTP 503), so on a refusal the app unloads the LLM and retries the load once.
- An unreadable plan is retried once with the error stated, then reported to the user. Nothing is generated from a plan the app could not read.

## 9. Data model

```mermaid
erDiagram
  COLLECTION ||--o{ IMAGE : "home of"
  COLLECTION ||--o{ PROMPT_HISTORY : has
  COLLECTION ||--o{ CHAT_MESSAGE : has
  COLLECTION ||--o{ JOB : "queued in"
  JOB ||--o{ IMAGE : produces
  INSTALLED_MODEL ||--o{ IMAGE : "checkpoint used"
  IMAGE }o--o{ LORA : "LoRAs used (by sha256)"
  INSTALLED_MODEL ||--o{ CALIBRATION_BASELINE : "measured once per engine version (pro, D48)"
  INSTALLED_MODEL ||--o{ GENERATION_TIMING : "timed per generation (pro, D48)"

  COLLECTION {
    uuid id
    string name
    uuid cover_image_id
    json defaults "CollectionDefaults (D35)"
    bool is_default
    datetime created_at
  }
  PROMPT_HISTORY {
    int64 id "autoincrement; recency order (D39)"
    uuid collection_id
    string prompt
    string negative_prompt "empty when none"
  }
  CHAT_MESSAGE {
    int64 id "autoincrement; order (D55)"
    uuid collection_id
    string author "user | agent"
    string kind
    json body
    uuid job_id "nullable"
    datetime created_at
  }
  JOB {
    uuid id
    uuid collection_id
    string mode "t2i|i2i|edit|inpaint|upscale|t2v|i2v"
    json request
    int batch_count "1 in the core (D69)"
    json seed_policy
    string status "queued|running|paused|done|failed|cancelled"
    int position
  }
  IMAGE {
    uuid id
    uuid collection_id
    uuid job_id
    string media_type "image|video"
    string file_path
    string thumb_path
    int width
    int height
    int64 seed
    json settings
    string prompt
    string negative_prompt
    string enhanced_from
    %% D48: generation time is kept in GENERATION_TIMING, not on the image row
    string engine_version
    datetime created_at
  }
  %% D69: installed_model, calibration_baseline and generation_timing are written only by the pro edition
  INSTALLED_MODEL {
    string id
    string kind "checkpoint|llm"
    string family
    string source "catalog|civitai|civarchive|local"
    json source_ids
    string sha256
    string path
    int64 size_bytes
    json file_manifest
    json license
    string license_version
    datetime license_accepted_at
    json trigger_words
    json example_prompts
  }
  LORA {
    string id
    string name
    string family
    string sha256 "unique"
    string relative_path "relative to the Models root"
    int64 size_bytes
    json trigger_words
    string notes
    string origin "NULL = imported or legacy, scan = folder scan (v15, D69)"
    datetime created_at
  }
  %% D48: one baseline per engine version, written only after a successful measured render
  CALIBRATION_BASELINE {
    string engine_version PK
    string model_id
    int width
    int height
    int steps
    float seconds
    float reference_seconds
    datetime measured_at
  }
  %% D48: one row per real generation; the estimator reads the newest five per key
  GENERATION_TIMING {
    string engine_version
    string model_id
    int width
    int height
    int steps
    int lora_count
    float seconds
    datetime created_at
  }
```

`JOB.mode` and `IMAGE.media_type` already cover the later phases (D7). The v1 executor only accepts `t2i`.

`CHAT_MESSAGE` rows reference jobs, not files (D7): a result message's `job_id` points at the job it queued, so a video result needs no schema change.

`lora` rows are not `installed_model` rows: a LoRA has no repo, revision or catalog sequence (D34). `sha256` is unique, so the same content never gets a second row. The folder scan (D69) writes rows with `origin = 'scan'` (migration `v15-lora-origin`): a file whose hash already has a row is not added again, and a hidden row is never un-hidden. The pro edition keeps import-only records and hides scan rows.

The core registers every migration, and migrations are immutable, so `installed_model`, `lora_source`, `calibration_baseline` and `generation_timing` exist in every library. Only the pro edition reads or writes them; their design is in mlx-create-pro: docs/HLD-pro.md (D69). The core writes `job.batch_count` as 1. Migration `v14-style-wording` (D65) stays registered in the core unchanged; it is a no-op on a new library.

### On-disk layout

```
~/Library/Application Support/mlx-create/
├── Library/                       # relocatable (Settings → Library location)
│   ├── library.sqlite
│   ├── Collections/<folder-id>/<yyyy-mm>/<image-id>.png|.mp4   # folder = collection the image was first saved into (D35)
│   └── Thumbnails/<image-id>.heic
├── Models/                        # relocatable (external drive supported)
│   ├── Weights/<org>/<repo>/      # checkpoints + enhancer LLMs (--model-dir)
│   ├── LoRAs/**/*.safetensors     # the user's files, found by the folder scan (D69); pro imports use <family>/<sha10>-<slug>.safetensors (D34)
│   └── .partial/                  # pro installs only: staging folders and manifests (D27)
├── Engine/                        # engine HOME: .mlx-serve/{logs,kv-cache,…}, pid
│   └── .mlx-serve/models → ../../Models/Weights (symlink)
└── Catalog/
    ├── catalog.json(.sig)                  # pro edition only (D69)
    └── PromptPacks/<family>.json(.sig)
```

Nothing is written to `~/.mlx-serve`, and other tools' model folders are not scanned (D17).

## 10. User experience

Canvas mode (D33):

```
┌─────────────────────────────────────────────────────────────────────────────────────────┐
│ [Collection: Portraits ▾]                                         [Qwen-Image 4bit ●] │
├──────────────────────────┬───────────────────────────────────┬────────────────────────┤
│ Prompt                   │                                   │ Gallery                │
│ a woman reading in a     │      current / selected result    │ newest first, paged    │
│ sunlit café, film grain… │  (live step preview while running)│ ┌────┐ ┌────┐ ┌────┐   │
│ [Enhance ⌘E]             │                                   │ │    │ │    │ │    │   │
│                          │                                   │ └────┘ └────┘ └────┘   │
│ Settings                 │                                   │                        │
│ Seed     random  42      │                                   │ ┌────┐ ┌────┐ ┌────┐   │
│ Size     1024 × 1024     │                                   │ │    │ │    │ │    │   │
│ Steps    20              │                                   │ └────┘ └────┘ └────┘   │
│ CFG      4.0             ├───────────────────────────────────┤                        │
│ Negative prompt          │ Running   [Pause]                 │ ┌────┐ ┌────┐ ┌────┐   │
│ low quality, blurry      │ ▣ 62%   ▢ queued   ▢ queued       │ │    │ │    │ │    │   │
│ LoRAs     compact rows   │                                   │ └────┘ └────┘ └────┘   │
│ [Generate ⌘↩]            │                                   │  ⋮ loads more on scroll│
└──────────────────────────┴───────────────────────────────────┴────────────────────────┘
```

- **Chat mode (D54):** the default view mode.
  - The collection's gallery fills the window at full width.
  - A floating chat container sits centred over it, about 700 pt wide, anchored to the bottom and always visible. It holds the text box and the last two messages.
  - A chevron unfurls the history to two thirds of the window height and folds it again; the gallery stays scrollable to its last row behind the folded container.
  - Clicking a gallery image shows it large in place of the grid, with the container still on top; Close or Esc returns to the grid.
  - While an image renders, the pending agent message shows a status line and a progress bar, and a placeholder in the job's aspect ratio, with a shimmer and step progress, sits first in the gallery and in the result message (D62); an edition's `GenerationHooks.runningEstimate` can turn the ring into time left. The finished image replaces it as the first, highlighted tile and opens large when nothing else is open (D63).
  - A result message shows its image as a thumbnail that opens large (D62). Several images per result and the "+N" chip come with the pro edition's jobs (`GenerationHooks.resultStripOverflow`, D69).
  - The empty Chat offers a few starter ideas that send on click. An edition can add content above them through `ModelManagementHooks.chatEmptyHeader` (the pro preview mosaic, D66).
  - Chat is ready when a vision-capable local language model is chosen or found automatically and an image model is available. Until then Chat shows the community setup copy with Show Models Folder and no text box (D69), which an edition can replace through `ModelManagementHooks.chatSetup`.
  - No prompt editor, settings, LoRA stack, queue strip or model chip.
- **Canvas mode (three panels, D33):**
  - Generation panel (left): a multi-line prompt editor that takes the height above the settings, with the **Enhance** button beside it (§8.8). The settings are inline, with no popover, and follow family capabilities (§8.3): seed and policy, size, steps, CFG scale and negative prompt, each shown only where the family allows it. The **LoRA stack** is an inline section of compact one-line rows that expand for weight and trigger-word chips, with a LoRA library sheet beside the model chip to pick LoRAs (§8.3, D34). In the core the sheet is one list of scanned LoRAs with Show LoRAs Folder and the copy "Add LoRAs by putting their .safetensors files in the LoRAs folder. MLX Create lists every file that fits a model it can run." (D69); tabs, import, rename and delete come through `LoRAHooks` (§6). Generate (⌘↩) and the error line are pinned at the bottom; an edition can add a control there through `GenerationHooks.composerAccessory` (the pro Images control). When no model can run, the settings area says "Choose an available model to see its settings."
  - Canvas (middle, top): the selected result or the live step preview, with zoom and pan; drop a PNG = restore. Shows the existing empty states (no models, only unavailable models, empty hint); with no model they say "Add a model to start" and offer Show Models Folder, and an edition can replace that content through `ModelManagementHooks.noModelsContent` (D69).
  - Queue strip (middle, under the canvas): the queue header (Running with the waiting count, Pausing, Paused; when idle, N waiting while any cell has not finished, N finished once only failed or cancelled cells remain, and Queue empty with no cells; with Pause, Resume and Clear) and one cell per job showing its status in words, its prompt and its progress. Jobs only; a failed or cancelled cell can be removed without changing its job row. Hidden when the canvas shows no models, only unavailable models or the empty hint, unless the edition's idle work is running (the header then shows `GenerationHooks.maintenanceStatus`; pro calibration) or the queue holds any job.
  - Gallery panel (right): all of the collection's finished images, newest first, as a justified grid in day sections (D64) that loads in pages; request groups come from `GenerationHooks.galleryGrouping` (pro). Clicking a thumbnail shows it in the canvas. Queued jobs never appear here.
  - Model chip listing the engine's image models, available or unavailable with the reason. A fit badge, an estimate and a browse row come from `ModelManagementHooks.modelTitle`, `modelDetail`, `modelWarning`, `modelChipFooter` and `modelsWindow`, and `GenerationHooks.modelEstimate` (pro, D69).
  - The dividers between the panels are draggable, and each panel keeps a minimum width.
- **Gallery mode:** decided in D52. A view mode of the main window (View ▸ Gallery, ⌘3) shows the gallery alone at full width; View ▸ Canvas (⌘2) returns to the three panels (D33, shortcuts amended by D54).
- **Models window:** pro edition (D69; design in mlx-create-pro: docs/HLD-pro.md). The core has no Models window, no "Models…" menu item and no Licenses tab; the user manages model folders in Finder through Show Models Folder. `ModelManagementHooks.modelsWindow` (`ModelsWindowHook`) adds the window, its menu command and the chip's browse row.
- **Onboarding:** the core has no download step. The first launch reads the memory tier (§11), then shows the empty states (Canvas) or the community Chat setup copy, both with Show Models Folder, until the user adds a model; the first collection exists from the start. Analytics opt-in joins when analytics is built (§8.10). A recommended starter set, licence acceptance and the Chat setup download screen (D60) are pro (mlx-create-pro: docs/HLD-pro.md).
- **Keyboard first:** ⌘↩ generate, ⌘E enhance, ⌘. cancel, ⌘1/⌘2/⌘3 Chat/Canvas/Gallery (D54), Return sends in Chat, ⌘R reuse settings of the selected image.

## 11. Memory and performance strategy

| Tier | Engine flags | Policy |
|---|---|---|
| 16 GB | `--max-resident-models 1` | One diffusion model resident. The enhancer swaps in and out. LoRA stack ≤ 4 recommended. Fit warnings before tight models are pro (D69) |
| 24–32 GB | `--max-resident-models 2` | Diffusion + enhancer co-resident |
| 48 GB+ | `--max-resident-models 3` | Image + enhancer + video model (phase 3) |

- `--max-resident-mem auto` caps everything to the Metal working set. The engine's preflight unloads idle models before a load that wouldn't fit (`docs/cli.md:98`).
- The agent LLM (4.79 GB preflight, D67) follows the enhancer's residency rule: below 24 GiB it swaps with the image model on every turn and check (D59 accepts the seconds); at 24 GiB and above it stays resident and is unloaded only when a media load is refused (§8.11).
- The app never runs inference in its own process, so its own footprint stays small. Thumbnails and the gallery use a bounded `NSCache` with downsampled ImageIO decoding.
- Pre-warm on model selection. Keep loaded while the queue is non-empty, and release after idle (`--idle-evict-secs`, tier-dependent).

## 12. Security and privacy

- The engine is bound to `127.0.0.1` and protected by a random per-launch API key, so other local processes can't drive it. LAN features are off.
- The engine accepts LoRA paths only from loopback (`src/gen.zig:5302`).
- *(Pro edition, D69.)* The Civitai API key is stored in Keychain and sent only over https to `civitai.com`, never to any other host and never in a URL. A redirect to another host drops it, and the key is never logged.
- Prompt packs are bundled with the app. In the pro edition the catalog and appcast are signature-verified and downloads are hash-verified (D69). Pickle formats are refused in every edition.
- The community core makes no network request of its own (§5).
- *(Pro edition, D69.)* Catalog preview images (D66) are fetched from the URL in the signed catalog only when a surface shows them, hash-verified before use, and requested with no cookie, user content or identifier.
- Prompts, images and file names never leave the device to our servers or analytics. In the pro edition Civitai itself necessarily sees which LoRAs the user looks up and downloads, but our servers and analytics never receive Civitai item IDs or names. Analytics is opt-in and content-free (§8.10).
- Conversations are stored only in `library.sqlite` and never leave the device. The agent LLM receives images over loopback only, and chat text is never written into image metadata (plan KTD17).
- Hardened runtime and notarization. No microphone or camera entitlements. Sandboxing is deferred to the LLD (mlx-serve's MAS variant shows the engine can run sandboxed, but App Store distribution is out of scope).

## 13. Phased roadmap

| Phase | Scope | Backend work |
|---|---|---|
| **v1.0** | Text→image on user-added FLUX.2-klein 4B/9B, Qwen-Image 2.1 (+Turbo), Krea-2 Turbo and Mage-Flow families, one image per job. LoRA folder scan with fit checks (D69). Enhancer with packs + LoRA context and a local language model. Collections (D35) + gallery + prompt search. Persistent queue with random and fixed seeds. Step progress (live previews when F1 lands). A1111 metadata and drop-to-restore. Chat mode with a local agent (D54–D59, D62, D67). The `Edition` seam with `AppExtensions` (D68, D69). The pro edition's v1.0 scope is in mlx-create-pro: docs/HLD-pro.md | F1 upstream PR |
| **v1.x** | Img2img variation (`strength`), instruction edit (`mode:edit`, `ref_images`, Qwen / Mage-Flow Edit), transparent PNG; the agent's refinements move to instruction edit (D57) | None, already in the engine. F3 optional |
| **v2.0** | Text/image→video (LTX, MiniMax-H3) with AVFoundation mux, video in collections and gallery, video prompt packs | None, already in the engine |
| **v2.x** | Inpaint/outpaint (mask canvas), upscale + hires-fix, community fine-tune import | F4, F5. Upscaler approach decided in the LLD |

## 14. Risks

| Risk | Impact | Mitigation |
|---|---|---|
| **SFW quality within supported families.** The Civitai LoRA supply for these families is thinner than for SDXL | Core promise feels partial | Enhancer packs tuned per family. Fine-tune import in v2.x. D41 allows adding families when supply demands it. The pro edition curates a vetted LoRA shortlist per family |
| Upstream velocity (~200 commits/month) and single-maintainer bus factor | API breakage on bump, stalled or rejected PRs | Deliberate pinned bumps gated by the contract suite; upstream-first PRs; fork-and-bundle escape hatch (§7.2) |
| 16 GB headroom | Swap thrash, OOM, slow enhance | Tier policies (§11), enhancer unload; the pro edition adds fit warnings and estimates |
| Agent quality on a 4B model | Wrong LoRA or model picks, a missed check | Plans are validated by the app; at most two LoRAs per plan; the user can choose a stronger local model in Settings |
| macOS 26.2 floor | Smaller addressable market | Accepted (D4) |

Risks of the pro edition's catalog, licences, downloads, Civitai and curation (payment processors and Civitai terms, model licences, the Qwen Research License, CivArchive, Civitai regional gating, the enhancer and agent picks) are tracked in mlx-create-pro: docs/HLD-pro.md (D69).

## 15. Open questions for LLDs

1. *(Moved to mlx-create-pro: docs/HLD-pro.md, D69.)* CivArchive API endpoints, auth, and rate limits.
2. *(Moved to mlx-create-pro: docs/HLD-pro.md, D69.)* Exact Civitai `baseModel` labels for each supported family (catalog data).
3. *(Moved to mlx-create-pro: docs/HLD-pro.md, D69.)* Enhancer model picks per tier (output of the evaluation in §8.8).
4. *(Moved to mlx-create-pro: docs/HLD-pro.md, D69.)* Pro-edition payment provider, trial shape and purchase flow (D40 settles one-time purchase; D68 supersedes the runtime unlock seam).
5. Analytics vendor.
6. App Sandbox on or off for Developer ID builds.
7. Upscaler approach for v2.x (Core ML in-app vs MLX engine).
8. Whether upstream accepts F1, and by which release.
9. *(Moved to mlx-create-pro: docs/HLD-pro.md, D69.)* Agent LLM per memory tier, and whether one model serves agent and enhancer (parked spike, D58).

## Appendix A: Reuse map from mlx-serve's Swift app (MIT)

The app code is tightly coupled to the menu-bar app (`ImageGenService` is `@MainActor` and depends on `ServerManager`), so we **copy and adapt** individual files with attribution rather than depend on the target.

| mlx-serve file (`app/Sources/MLXServe/…`) | Becomes | Adaptation |
|---|---|---|
| `Services/ServerManager.swift` | `MCEngine.EngineSupervisor` | Reuse `summarizeCrash` and the SIGTERM→SIGKILL helper; `HOME` override, models symlink, PID file and backoff are new (upstream has none); drop menu-bar/UI state |
| `Services/APIClient.swift`, `Services/MediaGenProgress.swift` (`MediaSSE`) | `MCEngine.EngineClient` | Typed events, preview frames, task cancellation |
| `Services/ImageGenService.swift` (`requestJson`, `decodePngB64`) | `MCEngine` request builders | Pure functions, reused nearly verbatim |
| `Services/ChunkedDownload.swift`, `Services/DownloadManager.swift` | `MCModels.ModelDownloader` (actor) and `MCModels.FileDownloader` (pro, D69) | Civitai bearer auth, redirect handling, SHA-256 verification |
| `Services/HFSearchService.swift` | `MCCatalogTool.HubClient` (pro, D69) | Catalog-driven repo resolution only |
| `Models/SystemMemoryInfo.swift`, `Services/SystemMetrics.swift`, `Models/MediaModelPicks.swift`, `Services/MediaBundle.swift` | `MCCatalog.HardwareProfile` / `Recommender` (pro, D69) | Add chip class and GPU cores; the calibrator is an executor step (D48) |
| `Services/MediaGen.swift` (`ImageModelPreset`, quality profiles) | Seed data for the catalog (pro, D69) | Moved from Swift literals into signed JSON |
| `Services/PromptRewriter.swift` | Seed content for prompt packs | Moved into per-family pack JSON |
| `Services/VideoGenService.swift` (`writeMP4`) | Phase 3 video muxer | Reused for rgb8 + PCM → MP4 |
