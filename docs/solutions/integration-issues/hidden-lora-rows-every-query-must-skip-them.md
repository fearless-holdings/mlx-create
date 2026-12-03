---
title: "A legacy hidden LoRA row leaks through every query that forgets to skip it, including the import dedupe"
date: 2026-10-22
category: integration-issues
module: MCLibrary/LoRALibrary
problem_type: logic_error
component: library_store
severity: medium
applies_when:
  - "Adding a query, import path or error message that touches the `lora` table or LoRA failure copy"
  - "Changing how legacy hidden rows are migrated, counted or skipped"
symptoms:
  - "Importing or picking the file a legacy hidden row names showed 'Already installed: <hidden name>' or attached nothing"
  - "A user LoRA named like a hidden one was renamed with a ' 2' suffix"
  - "The over-limit job failure exposed how many hidden rows existed"
root_cause: missing_filter
resolution_type: code_fix
tags: [d67, hidden-row, dedupe, privacy, failure-copy]
---

# A legacy hidden LoRA row leaks through every query that forgets to skip it

## Problem
Libraries written before D67 can still contain hidden `lora` rows. The rows and their files survive the upgrade for compatibility, but they are not user-facing and are never sent to the engine. "Invisible" depends on every reader remembering the filter. Reviewers found the same gap in the original implementation: `commitLoRA` looked a file up by `sha256` across all rows, so a user import or shelf pick of the same bytes returned the hidden row. The import summary printed its name, a shelf attach silently did nothing, and `attachSourceIfMissing` wrote provenance onto it. The name-clash set (`SELECT name FROM lora`) also leaked the hidden name through a ` 2` suffix.

## Guidance
- Treat the list of readers that must skip hidden rows as part of the compatibility contract. When a row is hidden by a flag, grep every `FROM lora`, `LoRARecord.filter` and `Column("sha256")` site, not just the ones that feed a list.
- Writers and dedupe paths matter as much as listings. `lora.sha256` is UNIQUE, so a user import of the same file cannot become its own row unless the hidden marker is cleared in the same write. The current import path does exactly that and then follows the ordinary duplicate or restored-row flow (D67).
- Counts and limits leak too. User-visible limits count only rows the user chose. A status line or failure message must not reveal that compatibility rows exist.
- Test with a seeded legacy hidden row against each public read and against the import of its own bytes (`LoRALibraryLegacyHiddenTests`). Check PNG invisibility with a positive control, and look for the 10-character A1111 hash form, not the 64-character hash that never appears.

## Why this matters
The visibility predicate is written out by hand in many places. A named request on `LoRARecord` would make drift harder. That refactor was not done here; it is recorded as a residual risk.

## References
- HLD D67 and `docs/lld/loras.md`.
- `Sources/MCLibrary/LoRALibrary.swift` (`commitLoRA` and `userLoRAFilter`).
