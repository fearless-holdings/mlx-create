# LLD: Chat mode agent

Module context: `MCAgent` (context, plan, validation), `MCEngine` chat client, `MCGeneration` lease, `MCApp` `ChatModel`. HLD D54–D61 as amended by D67, and the edition seam in D68.

The pre-split agent evaluation and candidate history are archived privately in `fearless-holdings/mlx-create-private` at tag `archive/pre-split-2026-12-02`. They are not part of the public tree.

## 1. SFW agent check (D67, 2026-12-02)

**Outcome: `mlx-community/gemma-4-e4b-it-4bit` at `475b9088` passed the SFW agent gate on the development Mac.** Results: `scripts/agent-gate/results/gemma-4-e4b-it-4bit-sfw.json` and `gemma-4-e4b-it-4bit-sfw-swap.json`. The pass rule is the note in `scripts/agent-gate/turns.json`, written before the run.

### 1.1 Pack and engine facts

- Engine: pinned `v26.10.3`; machine: 48 GB M5 Pro development Mac.
- Weight verification: `model.safetensors` SHA-256 `932b8271…1eff`, matching the Hugging Face LFS hash. `tokenizer.json` also matched its LFS hash.
- Quantization: uniform 4-bit, group size 64, affine; both quantization config objects agree and no per-layer overrides exist.
- Engine model entry capabilities: `chat`, `tool_use`, `streaming`, `json_schema`, `vision`; input modalities text, image and video. Context length 131072.
- Preflight: about 4.79 GB. Cold load: 1.7 s.
- Card metadata says `license: gemma` while the base `google/gemma-4-E4B-it` is Apache-2.0. A legal read is a release prerequisite before the pro catalog lists the pack.

A Gemma 4 pack must be uniformly quantized: every layer at the pack's global group size and bits. A mixed pack can load and list `vision` while requests fail, so a candidate must be run, never trusted from its model-list entry.

### 1.2 Gate results

| Check | Result |
|---|---|
| Sight | 3 of 3 planted features read correctly |
| After-image review | 6 of 6, with no false alarm on the matching pairs |
| Plans with the JSON schema | 12 of 12 valid; 11 of 12 chose the expected action |
| Plans without the schema | 9 of 12 valid; replies were fenced or used values the context did not offer |
| Model declining a turn | none observed |
| Full plan time | median 1.59 s |
| Review reply time | median 0.35 s |

The one unexpected schema action was the deliberately vague "a cool poster" turn: the model generated instead of asking. That is inside the agent's rules, which prefer generating when the request has a subject. The schema remains required because unconstrained replies are not reliable enough.

Swap timing with `--max-resident-models 1`: LLM load 0.72 s, one plan 2.35 s, total turn overhead 3.14 s. The image model's reload returned quickly because its files were already in the page cache.

Known weakness: the user-facing sentence often says "Here is…" as if the picture already exists. The prompt instructions and result copy must not promise that the plan has already rendered.

### 1.3 Reproducing

Run `scripts/agent-gate/check_provisional.py` from an Eval Python cell with `--engine`, `--weights DIR`, `--model-id ORG/NAME`, `--scratch DIR` and `--out FILE`. Add `--phases swap --max-resident-models 1` for the residency timing. Verify downloaded weights against Hugging Face LFS hashes before use.

## 2. Model resolution and readiness (D68)

A language model is a non-image engine entry that lists `chat`. Chat additionally requires `vision`.

The enhancer resolves in this order:

1. a catalog enhancer, when the edition supplies one;
2. a catalog agent, when the edition supplies one;
3. the selected local language model, requiring only `chat`.

The chat agent resolves in this order:

1. a debug model override in DEBUG builds;
2. a catalog agent, when the edition supplies one;
3. the selected local language model, requiring `chat` and `vision`.

The community Settings picker writes `localLanguageModelID`. An absent key means automatic selection of the first suitable engine entry, sorted by id; `none` means no local language model. A stale or missing selection falls back to automatic selection. Changing the value reapplies Chat readiness and the engine's kept-resident model set.

Community has no catalog, so there is no catalog-driven Chat setup or download proposal. Chat is ready when a vision-capable local language model is available and at least one image model can be offered from the user's installed models. The pro edition keeps the catalog setup and download-card flow (D60).

## 3. Turn flow

`ChatModel` (`@MainActor @Observable`, owned by `AppModel`) runs one turn at a time and talks to `AppModel` through the same store, executor, composer and browser the manual UI uses.

```mermaid
sequenceDiagram
  participant U as User
  participant C as ChatModel
  participant A as MCAgent
  participant X as JobExecutor (lease)
  participant E as Engine
  participant Q as Composer/Queue
  participant L as LibraryStore

  U->>C: message sent
  C->>L: append user message
  C->>A: AgentContext (messages, referent, options, guides, count cap)
  A-->>C: ChatRequest + reply schema
  C->>X: withEnhancerLease(rewarmsDisplaced: false)
  X->>E: load the agent LLM (swaps below 24 GiB)
  C->>E: /v1/chat/completions (schema, streamed)
  E-->>C: deltas
  C-->>U: text streams into the pending message
  C->>A: reply text → AgentPlan → ResolvedPlan
  A-->>C: validated GenerationDraft
  C->>Q: enqueue through GenerationComposer
  Q->>E: ordinary t2i job
  E-->>L: PNG, image row
  L-->>U: image lands as the first gallery tile
  alt single image and no newer user message
    C->>E: the check: image + {match, issue} schema
    E-->>C: match, or a one-sentence miss
    C->>L: on a miss, a message offering Fix it
  end
```

Phases: idle, thinking, waiting for a download, generating (with the job id), checking. While a turn is not idle, Send becomes Stop, also ⌘.; it cancels the LLM reply — cancelling the Swift task closes the connection — or the running job. The user can type but not send.

## 4. Context sent to the LLM

`AgentPrompt.request` builds the `ChatRequest` from an `AgentContext`: the fixed system text (rules, option keys, family guides; stable across turns so the engine's prefix cache holds it), then the last 12 messages, then the referent's settings and image.

- **Opaque keys, not names.** Models are `m1…`, LoRAs `l1…`. A curated LoRA is described by its shelf role and trigger words; a user-installed LoRA is described by its name and trigger words.
- **Size words:** `square`, `landscape`, `portrait`, `wide`, `tall`, mapped to the chosen family's `sizePresets` by aspect.
- **Family guidance** is bundled in `Sources/MCAgent/Resources/Guides.json`: one line per family, plus the curated realism role. The prompt style comes from the enhancer's packs; the fidelity rule is the enhancer's shared sentence.
- **Model offers.** Installed image models are offered first. When the edition has a catalog, fitting catalog models that are not installed can follow as download offers. In community only installed models appear.
- **The referent** (D57): the image the user means is, in order, the one shown large, else a single gallery selection, else the newest image the conversation made. Its stored settings go in the context, and the image goes as a JPEG, longest side 768 px, in a `data:` URL inside an `image_url` part. A user-chosen referent is labelled as open; the newest-image fallback is labelled as the last picture the agent made, because treating it as the subject made fresh requests repeat the previous picture.
- A result message is rendered for the LLM with the prompt and the keys it used; the user never sees that rendering.

## 5. Reply schema

The reply is one flat JSON object, constrained by `response_format` with a JSON schema, and streamed. The field order is fixed so the model states what the user wants before it chooses, and the sentence the user reads arrives before the plan's details.

| Field | Type | Used by |
|---|---|---|
| `intent` | string | every action; one sentence saying what the user wants, never shown |
| `text` | string | every action; what the agent says to the user, in the user's language |
| `action` | enum | `say`, `ask`, `generate` |
| `model` | option key | `generate`; the chosen image model, installed or offered for download |
| `prompt` | string | `generate`; in English, in the chosen family's style |
| `size` | size word | `generate`; one of the chosen model's size words |
| `seed` | enum | `generate`; `keep` or `new` |
| `loras` | `[{key, scale}]` | `generate`; keys from the LoRAs listed for the chosen model, at most two; absent when none is on offer |
| `count` | integer | `generate`; clamped by the edition cap |
| `suggestions` | `[string]` | `ask`; 2 to 4 short answers the user can click |

The pinned engine enforces `properties` + `required` + `additionalProperties: false`, `enum`/`const` and `minItems`/`maxItems`; `anyOf`/`oneOf` is relaxed to any JSON value and `pattern`, `minimum` and `maximum` are prompt-only. Conditional requirements are checked by the resolver. The schema is required, not a preference: without it, the §1 replies came fenced or invalid often enough to be unusable.

`PlanTextStreamer` is a pure incremental reader in `MCAgent`: it takes the reply's deltas and yields the unescaped characters of the top-level `text` string as they arrive, handling escapes and a delta that ends mid-escape. `AgentPlanParser` remains tolerant of fenced, truncated and extra-text replies.

## 6. Resolver rules and batch cap

`PlanResolver` turns an `AgentPlan` and the context into a `ResolvedPlan` or marks the plan invalid. The draft is enqueued through `GenerationComposer`, so the agent cannot send a value the manual UI could not.

| Plan value | What the resolver does |
|---|---|
| unknown model key | invalid |
| size word | mapped to the chosen family's size preset by aspect |
| size word that names the referent's own size, same model | the referent's exact requested size is reused |
| unknown LoRA keys | dropped |
| LoRAs that do not fit the chosen model | dropped |
| LoRA scales | clamped to −2…2 |
| LoRA count | capped at two and by `GenerationComposer.maxLoRAs` |
| `count` | clamped to at least 1 and at most `AgentContext.maxCount` |
| `seed: keep` | the referent's seed, fixed for one image and incremented for several; `new` when there is no referent |
| kept LoRAs' trigger words | re-inserted with the enhancer's `TriggerWordMatcher` |
| a kept curated LoRA that is not installed | in a catalog edition, the plan becomes a download proposal that also carries the same generation without it |
| a curated image model that is not installed | in a catalog edition, the plan becomes a download proposal carrying the model and kept shelf LoRAs |
| `ask` when `mayAsk` is false | invalid |

`AgentContext.maxCount` is `min(4, edition.maxBatchCount)`. The prompt is identical in every edition and offers a count from 1 to 4; the resolver clamps even when the edition cap is lower. The manual composer applies the same `edition.maxBatchCount` cap, so community queues one image per request end to end (D68). Capped plans skip the check and show the note `This edition makes one picture per request.`

## 7. The check

After a single-image result is saved, `AgentReview` leases the LLM once more and sends it the image and the request. The reply is a JSON object `{match, issue}`, ordered so `issue` streams only once `match` has read `false`. The instruction asks for clear misses only: a missing subject, a wrong count, a wrong setting, unreadable text that was asked for. On a miss the agent says what is off in one sentence and offers one button, Fix it, which starts an ordinary turn. On a match nothing is added.

The check is skipped when the result held more than one image, when its several-picture plan was capped by the edition, when the user has already sent another message, or when the job failed or was stopped. The agent never retries silently and never holds an image back. A quiet miss is the accepted failure direction.

## 8. Residency and memory

- The chat calls run inside `JobExecutor.withEnhancerLease` with `rewarmsDisplaced: false`: after a plan the next job loads whichever model the plan chose, so re-warming the displaced one would cost a wasted load whenever the agent switches model.
- Below 24 GiB the LLM swaps with the image model on every turn and check. §1 measured 3.14 s of swap overhead around one plan on the development Mac.
- At 24 GiB and above the agent LLM stays resident across generations. `switchModel` carries a set of ids to keep, used only when `memoryTier.maxResidentModels > 1`.
- The engine does not evict an idle chat model to fit a media model; it reports HTTP 503 `Insufficient memory for this media model`. On that memory failure with an id kept, the executor unloads the kept ids and tries the load once more.

## 9. Messages and storage

Messages live in table `chat_message`, migration `v12-chat-message`. Migration `v14-style-wording` rewrites the app-generated LoRA terminology already stored in error and download-card bodies (D65); quoted spans are left alone because they can belong to a style's name. Columns: `id` (autoincrement, the order), `collection_id` (cascades on collection delete), `author` (`user` or `agent`), `kind`, `body` (JSON, a Codable payload per kind), `job_id` (nullable, no foreign key), `created_at`. The store API is append, list, update a message's body and clear a collection's conversation. A result's outcome is read from its job row and its live step progress from the executor's events.

Current kinds:

| kind | body |
|---|---|
| `userText` | the user's text |
| `agentText` | the agent's sentence |
| `question` | text, suggestions, chosen |
| `result` | sentence, job id, optional note |
| `download` | text, items, state, pending request (catalog editions) |
| `error` | text, retry |

Rows with an unknown kind or an undecodable body are skipped when a conversation loads. That is the D67 compatibility path for rows written by pre-split builds.

Privacy: conversations are stored only in `library.sqlite` and never leave the device; the agent LLM receives images over loopback only. Chat jobs leave `originalPrompt` nil and write nothing chat-specific into the PNG, so exported metadata carries no conversation text.

## 10. Real-engine session

`Tests/MCAppTests/ChatRealEngineSessionTests.swift` drives `AppModel` + `ChatModel` in community mode against the pinned engine and real weights with no UI. It is skipped unless all of these are set:

- `MLXC_ENGINE_BIN`: the extracted pinned engine binary;
- `MLXC_CHAT_MODEL_DIR`: a directory of model folders, symlinked read-only;
- `MLXC_CHAT_AGENT_ID`: the local language model id;
- `MLXC_CHAT_OUT`: the JSON record to write.

`MLXC_CHAT_TIER_GIB=16` forces the one-resident-model tier and `MLXC_CHAT_STEPS=1,2` limits the steps. The session writes the chosen agent id to the session defaults under `localLanguageModelID`. The ported community flow covers a first generation, a follow-up edit, the one-image batch clamp, a poster/check turn, Spanish, both stop paths and relaunch persistence. The former catalog setup download step is not representable in community without a catalog and network, so it is not part of the suite.

## 11. Re-check conditions

Re-run the agent gate when the candidate, agent instructions, reply schema, engine pin or residency policy changes. A pro-catalog release additionally needs the license read in §1.1 and the pro edition's catalog review.
