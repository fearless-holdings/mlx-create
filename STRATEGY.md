---
name: mlx-create
last_updated: 2026-12-02
---

# MLX Create Strategy

## Purpose

Good image generation costs either money (subscriptions or API credits on cloud services) or expertise (Comfy workflows to wire and tweak, models and LoRAs to match to your hardware), so most people who want it are locked out. On a Mac, running a model is no longer the hard part; getting a great image is.

## Positioning

We make it free and easy. You generate on the Apple Silicon Mac you already own, privately and with no per-image costs. The expertise is baked in: the app makes the technical calls (model fit, LoRA compatibility, per-family settings), keeps controls minimal, and advises on the prompt instead of handing over a settings panel. A cloud service can't truthfully claim "free to run", and a Comfy-class tool can't claim "nothing to learn".

MLX Create is a safe-for-work creative studio: photography, illustration, posters and design. Every curated model, LoRA and prompt pack is chosen for SFW use and a license we can stand behind (HLD D67).

## Editions (open core)

The core is open source and free; convenience, curation and extra features are paid (HLD D68).

| Free (open source) | Paid |
|---|---|
| No binary: build it yourself; no closed releases | A signed, notarized binary with an easy install |
| No catalog: find and add your own models | A curated catalog with one-click install, recommendations for your Mac, optimized models (in due time and where the license allows), hosted privately or proxied from our backend (depending on the model's or platform's terms) |
| No extra features | Batch generation now, more features later |

_The line between them:_ the free core stays a complete studio for anyone who builds it and brings their own models; paid value is the binary, curated content, services and extra features.

## Users

**Primary:** The curious Mac owner: has a capable Apple Silicon Mac, wants great images, has never run a model. They're hiring MLX Create to make the image in their head, privately, without learning the stack. They buy the paid edition.

**Secondary:** The developer who builds the free core from source and brings their own models.

## Boundaries

- No expert knobs: no sampler or scheduler pickers, no Advanced panel, nothing the user must understand to get a good image.
- SFW only: no adult features, curated adult content or NSFW marketing in any edition.

_Resist a change when:_ it makes the user learn something to get a good image, or trades result quality for reach or features.

## Key metrics

- **Time to first kept image**: first launch to the first image the user keeps, model download included; opt-in content-free analytics (vendor open, HLD §15).
- **Failed generation rate**: share of jobs ending in OOM, LoRA mismatch or engine error; opt-in analytics, from the job outcome the app already records.
- **Week-4 active generators**: share of buyers still generating in their fourth week; opt-in analytics.
- **Weekly new buyers**: purchases of the paid edition per week; the payment provider (open).

## Tracks

### Expert in the box

The knowledge an expert would bring, built into the app: per-family enhancer packs and defaults, LoRA fit checks, plain-language errors.

_Why it serves the approach:_ it is the "nothing to learn" half of free and easy.

### Zero to first image

First launch to a kept image on this Mac with no decision the user can't make: catalog, on-device calibration, recommendations that fit the machine, one-click downloads (paid edition).

_Why it serves the approach:_ easy has to hold from the first minute, or the user never reaches a good result.

### Curated quality and supply

Great output in every family we offer: curated SFW LoRAs, prompt packs tuned per family, permissively licensed models, and optimized or hosted models where the license allows. The engine is a means, not a constraint.

_Why it serves the approach:_ free and easy is worthless if the image isn't the one they wanted.

## Brand

**One-liner:** Your Mac. Your images.

**Key message:** Generate on the Mac you already own, privately, with nothing to learn.
