# Security policy

## Reporting a vulnerability

Report security vulnerabilities privately through GitHub's private vulnerability reporting for this repository: <https://github.com/fearless-holdings/mlx-create/security/advisories/new>.

Do not open a public issue for a vulnerability. Include the affected commit or release, macOS version, hardware, reproduction steps, and the impact you believe is possible. Remove private prompts, generated images, file names, and model names that are not needed to reproduce the report.

## Local-only security model

MLX Create runs inference in a bundled `mlx-serve` child process. The app is designed around these boundaries:

- The engine listens only on `127.0.0.1`.
- Each engine launch uses a random per-launch API key with strict key enforcement.
- The engine runs with its application-support directory as `HOME`; it does not write to `~/.mlx-serve`.
- Prompts, images, file names, and library data are not sent to project analytics or project servers.
- Model weights must use `.safetensors`; pickle-based formats are rejected because they can execute code when loaded.
- Downloaded engine archives are checked against the SHA-256 recorded in `engine.lock` before use.

These boundaries reduce exposure; they do not make a malicious model, LoRA, or compromised dependency safe. Only use files from sources you trust.

## Supported versions

Security fixes apply to the latest commit on `main` and the newest tagged release.
