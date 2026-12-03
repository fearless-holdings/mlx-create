# LLD: LoRA library and stack

Implements the core part of HLD D34 and the LoRA folder scan of D69, with the plan `docs/plans/2026-10-19-1341-feat-lora-support-and-management-plan.md` for fit, stack and job handling. The pro edition's LoRA features (in-app import, rename and delete, the Civitai tab with browse and download, the curated shelf in the Recommended tab, Hugging Face downloads, `lora_source` provenance and previews) are designed in mlx-create-pro: docs/lld/loras.md. CivArchive stays deferred.

## Data and files

- Table `lora` (migration `v4-lora`, `LoRARecord`): id, name, family, `sha256` (unique), `relative_path`, size, trigger words, notes, created. Migration `v5-lora-source` adds a nullable `variant` and the `lora_source` table, which only the pro edition reads or writes. Migration `v15-lora-origin` adds `lora.origin TEXT`: NULL means imported or legacy, `'scan'` means the folder scan created the row (D69). Migration `v16-lora-file-revision` adds `lora.file_revision TEXT`, an opaque device/inode/size/change-time snapshot the scan stores for the file it hashed. Every migration stays registered in the core and is never edited.
- Files live anywhere under `Models/LoRAs/`, outside `Weights`. Rows and jobs store the path relative to the Models root (D17). `LibraryStore` and `JobExecutor` both take `modelsRoot`. Files the pro edition imports use `Models/LoRAs/<family>/<sha10>-<slug>.safetensors`; scanned files keep the path the user chose.
- `enqueueJob` validates each frozen LoRA (row, hash, file) inside its own write transaction, so a row that changes cannot slip between the check and the job.
- **Sweep (both editions, D69).** At open the store removes regular-file `.partial` leftovers under `Models/LoRAs/`. A `.partial` directory is the user's folder and is left alone. It never deletes a `.safetensors` file, referenced or not: a file the user dropped there is the user's.

## Folder scan (community, D69)

The community edition adds LoRAs only through the folder. There is no import, drag-drop, rename or delete in the app.

- **Where and when.** `LibraryStore.scanLoRAFolder(registry:) -> LoRAScanResult` in `Sources/MCLibrary/LoRAFolderScan.swift`, called by `AppModel.refreshLoRALibrary()`, which `AppModel.start()` runs once the folder options are set and the LoRA sheet's refresh runs again. There is no file watcher; the sheet's refresh and reopening the app pick up changes.
- **What is read.** Every regular file under `Models/LoRAs/**` with the `.safetensors` extension. `.partial` files, non-regular files and other extensions are skipped. A file already named by any row's `relative_path`, hidden rows included, is skipped.
- **Per new file.** Read the safetensors header (bounded, as for every LoRA), classify it by fingerprint (see Fit). An unmatched or ambiguous file is not listed and nothing is written for it. A matching file is hashed. If a row with that SHA-256 already exists, that row wins and nothing is added; a hidden row is never un-hidden. Otherwise a row is inserted with the file name without its extension as the name (made unique), the relative path verbatim, the classified family and variant, `origin = 'scan'` and no trigger words.
- **Changed and vanished files.** A scan row whose file no longer exists is deleted on the next scan (`LoRAScanResult.removedIDs`), as is one whose file revision no longer matches. Rows without `origin = 'scan'` are never deleted by the scan. A scan hashes a file whose revision changed. When the bytes still match the row's SHA-256 the scan refreshes that row's stored revision in place, so rewrites that keep the content intact do not churn the library or break frozen jobs; different bytes, including a same-size replacement, delete the row and list the file afresh.
- **Unlisted files.** Every file the scan did not list comes back in `LoRAScanResult.unlisted` as a `LoRAUnlistedFile` with its `relativePath` and a reason: `.refused(LoRAImportError)` (header unreadable, or it fits no family or several), `.duplicate(listedAs:)` (the library already holds that content) or `.unreadable(reason:)` (the file could not be hashed). `AppModel.loraUnlistedFiles` keeps the last scan's list in memory, and the LoRA sheet shows it as a collapsed list with each file's `message(_:)`; nothing about these files is stored.
- **LoRA sheet.** One list with no tabs, a read-only detail pane (facts, path, trigger words, Show in Finder), a Show LoRAs Folder button and the copy "Add LoRAs by putting their .safetensors files in the LoRAs folder. MLX Create lists every file that fits a model it can run."

## Extension points (D69)

An edition changes the LoRA library through `AppExtensions.loras` (`LoRAHooks`, `Sources/MCApp/Extensions/LoRAHooks.swift`) and `AppExtensions.vocabulary` (HLD §6, Extension points). Every member defaults to the community behaviour.

- **Store options.** `LoRAHooks.folderOptions` is a `LoRAFolderOptions` (`MCLibrary`): `scansFolder` (whether `scanLoRAFolder` does anything) and `listsScannedLoRAs` (whether `origin = 'scan'` rows are user-facing). `.standard` has both on. `AppModel.start()` passes it to `LibraryStore.setLoRAFolderOptions(_:)` before the first scan and the first listing. `LibraryStore.userLoRAFilter` is the SQL every user-facing LoRA query applies: it hides legacy always-on rows (D67) and, with `listsScannedLoRAs` off, scan rows. `loras()`, `loraRecord(id:)`, `loraRecord(sha256:)`, `loraTotalBytes()` and the executor's lookup all use it.
- **Sheet.** `sheetTabs` (`LoRASheetTab`: `id`, `title`, `content`), `listTabPosition`, `listTabTitle` and `initialSheetTab` add tabs beside the list; with none there is no picker. `listToolbar`, `emptyState`, `rowAccessory`, `detail` and `listHeader` add to or replace parts of the list; each view gets a `LoRASheetContext` (`showTab`, `showMessage`, `clearSelection`, `showsLibraryList`). `sheetClosed` runs when the sheet closes.
- **Composer and drops.** `composerStatus` adds a row to the composer's LoRA section; `fileDrop` makes the composer and the sheet accept file drops. With nil there is no drop target.
- **Enhance.** `examplePrompts` supplies example prompts per LoRA for the enhancer; with nil Enhance uses only the name and trigger words.
- **Wording.** `Vocabulary(lora:)` carries a `LoRATerms` (`MCEngine`: `one`, `many`, `titleOne`, `titleMany`, `place`, `restoreAdvice`; `.standard` says "LoRA", "LoRAs" and "the LoRAs folder"). The app reads it as `AppModel.loraTerms`; `JobExecutor.setLoRATerms(_:)`, `EngineError.userMessage(_:)`, `FailureMapping`, `LoRAImportError.message(_:)`, `LoRAUnlistedFile.message(_:)`, `LoRAFit.reason(_:)` and any `LoRAWordedError` take the same value, so no copy hard-codes the word. The folder's own name stays "LoRAs" ("Show LoRAs Folder"). Migration `v14-style-wording` (`StyleWordingMigration`) stays registered unchanged.

The pro edition sets `LoRAFolderOptions(scansFolder: false, listsScannedLoRAs: false)` so it keeps import-only records, adds the Recommended and Civitai tabs, import, drag-drop, rename and delete through these hooks, keeps its import, rename, delete and `lora_source` store code as `LibraryStore` extensions over `readDatabase(_:)`/`writeDatabase(_:)`, and says "Style" (D65; mlx-create-pro: docs/lld/loras.md).

## Fit

`families.json` carries `loraFingerprints` per family: alternative layouts. Each has tensor-name patterns (prefix, suffix or substring, all required), shape hints (a tensor whose name matches must have `shape[dimension] == size`, all required) and block counts. Wrapper prefixes (`base_model.model.`, `diffusion_model.`, `transformer.`) are stripped before matching. A family with no fingerprint accepts no LoRAs. Flat kohya names (`lora_unet_...`) are not supported. Fit is per family; klein 4B and 9B are told apart by shape (3072 vs 4096), not by name.

The size variant (`4b` or `9b`) is reported with the family id: `classifyLoRA` returns an optional `variant` from each fingerprint, so a 9B file is not gated as 4B. Klein's `4b` and `9b` fingerprints carry the variant; Krea and Qwen have none.

Block counts are the full model's block count. A LoRA may cover only some blocks (partial coverage is accepted), but a file matches only when every `family.N.` index is below the count, so a file reaching a block the model lacks matches nothing. The counts are observed: highest index in the real samples plus one (klein BFL 5 double blocks, klein diffusers 8, Krea 28, Qwen 32). They are not read from model configs, so a model with more blocks would be refused, never misclassified.

Fingerprints come from real LoRA headers, read by HTTP range on 2026-10-19. The fixtures in `Tests/MCFamiliesTests/Fixtures/lora-*.json` keep the real tensor names and shapes, reduced to one tensor per module name plus the first and last block; the tests assert the classification on those fixtures. Samples: FLUX.2 klein 4B (BFL layout, hidden 3072, `double_blocks` 0-4 seen); klein 9B in BFL (hidden 4096, `double_blocks` 0-7) and diffusers layouts (`transformer_blocks` 0-7, `.lora_A.weight` keys); Qwen-Image 2.1 attention-only (`.lora.down.weight`) and ai-toolkit (`.lora_down.weight`, with `img_mlp.gate_up`), hidden 4096, blocks 0-31; Krea-2 native (`blocks` 0-27, hidden 6144, `attn.wq`) and diffusers alias (`transformer_blocks` with `attn.to_gate`).

Discriminators. Klein's diffusers layout uses `.lora_A.weight` and Qwen's uses `.lora.down.weight` or `.lora_down.weight`. Klein and Qwen attention share hidden 4096 and the same module names, so on attention-only files the key suffix is the only separator. Klein's diffusers alternative requires `.lora_A.weight`, and Qwen's attention alternatives require their down suffixes. Partial-block Qwen files (blocks 0-7) therefore classify as Qwen, and a klein file never falls into Qwen by reaching a low block index.

Qwen PEFT layout (2026-10-20). A Civitai file can use PEFT keys with no wrapper prefix, an adapter infix and unfused MLP names (`transformer_blocks.N.attn.to_q.lora_A.default.weight`, `img_mlp.gate_layer`, `img_mlp.proj`; sample: Radiance Chrome Voluptuous, QwenImage2.1 v1.0, 448 tensors, header read by range request). Qwen's fourth fingerprint keys on `img_mlp.gate_layer` instead of a key suffix, so any suffix style classifies. Klein names its MLP `ff.linear_in` and never uses `img_mlp.gate_layer`, so the two stay apart. A Qwen LoRA that trains attention only and uses `.lora_A` keys is still unmatched, because on those files the suffix was the only separator from klein 9B. Kohya flat names (`lora_unet_...`), which the engine accepts, are still not classified.

Engine support (2026-10-21). Engine v26.10.2 had no Qwen-Image LoRA key mapping, so a Qwen LoRA ended in HTTP 400 "no modules matching" and the app greyed Qwen LoRAs behind an `engineAppliesLoRAs` flag. Upstream PR 849 shipped in v26.10.3-pre-release.1, which `engine.lock` now pins. The flag, `LoRAFit.engineCannotApply` and the library item's `engineBlockedReason` were removed in the same change, so Qwen LoRAs fit like any other family's. Verified against the real engine, see below.

Known residual risk: a klein file in diffusers names that uses `lora_down` or `lora.down` keys and touches only blocks 0-7 matches Qwen. No such sample exists, so this is checked by simulation only, not by a real file.

Known gap: keys outside the listed block runs (`img_in`, `txt_in`, time embeddings, Krea `txtfusion`) are not checked against any pattern, because no fingerprint lists them. A file that mixes valid family keys with foreign keys is still accepted.

### Size variant

- `LoRAFingerprint` gains an optional `variant`, and `classifyLoRA` reports it with the family id. Klein BFL 4B (hidden 3072) gives `4b`; klein 9B (hidden 4096, BFL or diffusers layout) gives `9b`. Krea and Qwen give none.
- The variant is stored on the `lora` row. A LoRA whose variant differs from the selected model's is greyed out, for every row, scanned or imported. A null variant is never gated. The selected model's variant comes from its engine architecture string (`flux2-klein-4b` gives `4b`). The klein 9B string is unverified.

## Job and record

`JobRequest.loras` freezes the enabled, fitting, non-zero rows at enqueue (max 8, order kept). The executor checks each file exists, sends absolute `lora_paths` and `lora_scales` (both omitted when empty), and saves `ImageSettings.loras` from the frozen entries, so a later rename does not change what an image records. The A1111 `parameters` line gains `Lora hashes` (first 10 hex of the SHA-256) only when LoRAs were used.

## Errors

- A missing file fails the job before the engine call, retryable, naming the LoRA. If the scan removed the frozen row and later recreated it when the exact file returned at the same path, the executor accepts the new row by the frozen path and SHA-256, so Try Again recovers.
- A file that no longer holds the frozen SHA-256 fails the job before the engine call, non-retryably. Scanned rows normally answer that check from the stored file revision; only a changed revision is hashed, so a same-size replacement is still caught.
- Engine HTTP 400 containing `no modules matching` maps to a non-retryable message that names the LoRA and model.
- Both messages use the edition's `LoRATerms` (`FailureMapping.failure(for:terms:)`, `EngineError.userMessage(_:)`).

## Verified against the real engine (v26.10.2, 2026-10-19)

Krea-2 Turbo (mixed 4/8) with `gokaygokay/Krea-2-Realism-LoRA` (469 MB), launched as the app does (loopback, `--api-key-strict`, isolated `HOME`):

- The shipped importer classifies the file as `krea-2-turbo`.
- The engine accepts `lora_paths` pointing outside `--model-dir`. The image differs from the no-LoRA image for the same seed and is identical across two LoRA runs.
- Omitting both LoRA keys is accepted.
- A LoRA with no matching modules returns 400 `{"error":{"message":"LoRA(s) have no modules matching this model's DiT — wrong LoRA for this architecture?"}}`.
- A relative or missing path returns 400 `'lora_path'/'lora_paths' must be absolute path(s) to .safetensors file(s)`.
- The engine needs `POST /v1/models/rescan` after the model directory is set, and the load id is the full folder name, not the short id.
- Not yet verified: fingerprints for FLUX.2 klein match the real headers but have not been checked against a loaded model, and the GUI is untested.

## Verified against the real engine (v26.10.3-pre-release.1, 2026-10-21)

Qwen-Image 2.1 Turbo (8-bit), launched as the app does, with two Qwen LoRAs from the library (`high-resolution`, `canon-ultrareal`; both classified `qwen-image-2.1-turbo` by the shipped importer):

- Each LoRA at strength 1.0 changes the image against the same seed without a LoRA, and the result is a coherent portrait (viewed). Generation took about 7 s at 512×512, 8 steps.
- A klein LoRA sent to the Qwen model still returns 400 `LoRA(s) have no modules matching this model's DiT`, so the error mapping above stays reachable.
- On the non-turbo 4-bit pack, strength -1.0 changes the image, strength 0 reproduces the no-LoRA image exactly, and two LoRAs at 0.7 differ from either alone.
- Not verified: the GUI path (stack row, Add, generate), and a LoRA that carries only attention keys with `.lora_A` suffixes (still unclassified, see "Fit").

## Stack cap and legacy rows

- **Cap.** The per-request cap is 8 user-selected LoRAs, enforced in `addToLoRAStack` and `setLoRAStack`. The refused-add message states the cap.
- **Legacy hidden rows (D67 compatibility).** Libraries written by pre-split builds can contain rows marked by the retired hidden-application feature. Those rows stay in the database and their files stay on disk (the store never sweeps a `.safetensors` file), but ordinary lookups and library projections never return them and the executor never sends them. A frozen job entry naming one fails as missing before the engine is asked. The folder scan never un-hides such a row: a scanned file with the same SHA-256 adds nothing. In the pro edition, importing the same content explicitly clears the hidden marker in the same write (mlx-create-pro: docs/lld/loras.md).
- **Krea 2 text-fusion layout.** `families.json` carries a third `krea-2-turbo` fingerprint for full-rank `lora_down`/`lora_up` tensors under `diffusion_model.txtfusion.layerwise_blocks.*` and `.refiner_blocks.*` (2560-wide attention), read from a real header: block counts 2 and 2. It is family-fit evidence only; no content is applied automatically.
