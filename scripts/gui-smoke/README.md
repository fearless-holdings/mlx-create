# GUI smoke runner

`run_smoke.py` runs the `MLXCreateUITests` UI tests against the real app and engine (HLD D50, `docs/lld/gui-smoke.md`). It is local only: it needs a real model and a free machine, so it is not part of `swift test` or CI.

## One-time setup

1. `sudo DevToolsSecurity -enable` (Developer Mode; needs an admin password). Check with `DevToolsSecurity -status`.
2. The first `xcodebuild test` shows a system authentication prompt for UI testing. Answer it at the Mac (Touch ID or password). Until then the log says "System authentication is running".
3. `brew install xcodegen` (2.46 or newer).

## Run

Run it under `caffeinate -d`: XCUITest cannot act on a sleeping display, and a run whose display sleeps mid-test stalls with the app idle at 0% CPU — it does not fail, it hangs. Plain `caffeinate` prevents system sleep but not display sleep.



From an Eval Python cell, with mlx-create quit:

```python
import subprocess, sys
r = subprocess.run(
    ["caffeinate", "-d", sys.executable, "scripts/gui-smoke/run_smoke.py",
     "--models", "<Models/Weights dir>", "--model-id", "Runpod/FLUX.2-klein-4B-mflux-4bit"],
    capture_output=True, text=True)
print(r.stdout, r.stderr)
```

`--models` is a directory holding model folders as `ORG/NAME`; the app's own `~/Library/Application Support/mlx-create/Models/Weights` works. The model is symlinked into a throwaway home, never copied.

`--agent-models DIR --agent-model-id ORG/NAME` adds the Chat flow: the agent LLM pack is symlinked in the same way, the app launches into Chat mode, and the test sends `a lighthouse on a cliff at sunset`, opens the finished tile large, sends `make it night`, then exercises the mode switcher, both by clicking its toolbar segments and by ⌘1/⌘2/⌘3, checking that the highlighted segment follows each mode. Without the flags only the Canvas flow runs and the command is unchanged.

One run at a time: the runner holds an exclusive `fcntl.flock` on the per-user `~/Library/Caches/mlx-create/gui-smoke-com.fearless.mlx-create.lock` for the whole run, so sibling worktrees cannot overlap either and refuses (NOT RUN, exit 2) while another run holds it or any process still carries `-MLXCSmokeHome` in its argv. Two overlapping XCUITest sessions fight over focus and fail each other's steps. The real `com.fearless.mlx-create` preferences are snapshotted with `defaults export` before the run and the whole domain is re-imported after it — failure and interrupt included — because `UserDefaults.standard` ignores the throwaway home.

`--extra-model-id ORG/NAME` (repeatable) symlinks another installed model into the homes: the folder is ORG/NAME under `--models`, or a flat NAME folder there for a hand-placed install. The Chat flow's model choice is the agent's, so the run is only deterministic when no choice is missing. The community app offers the agent only the installed models; a pro-edition run should link every catalog image model (today FLUX.2 klein, Krea 2 Turbo and Qwen-Image 2.1 Turbo) so the agent cannot pick one that is missing and answer with a download card.

Exit codes: `0` a test ran to completion and passed; `1` the run started and failed (build, timeout, test failure, or the real library or preferences changed); `2` NOT RUN, never a pass: no model configured, model folder missing or without `config.json`/`model_index.json`, mlx-create already running, Developer Mode off, or a test that skipped itself.

Evidence lands in `build/gui-smoke/<timestamp>/`: `screenshots/NN <step>.png` (a failing run adds `NN <step> FAILED.png`), `attachments/` (screen recording, hierarchy dumps), `result.xcresult` and `xcodebuild.log`. The runner prints the failing step and its last screenshot, and per-phase times. Old runs are not pruned.

For the pro edition, invoke the same runner through the pro checkout's `core/` submodule and name the pro project: `python3 core/scripts/gui-smoke/run_smoke.py --project-dir . --project MLXCreatePro.xcodeproj --scheme MLXCreatePro --test-target MLXCreateProUITests` plus the usual model flags. The evidence still lands under the pro checkout's `build/gui-smoke/`.

The runner also restores the real `com.fearless.mlx-create` preferences the app wrote (`UserDefaults.standard` ignores the throwaway home) and fails the run if the real library under `~/Library/Application Support/mlx-create` changed. The community app has no calibration (D69), so the first generation starts without a measurement. A pro-edition build calibrates in the throwaway home first (D48), shown as its maintenance status, which takes minutes.

The window always runs on the laptop's built-in display, whatever monitors are plugged in. macOS may open it on an external display, where XCUITest's `window.screenshot()` fails ("Failed to create screenshot"), so the runner moves it onto the built-in screen through System Events as soon as it exists; the test then waits for that. With no built-in display active (lid closed) the run is NOT RUN. The terminal that starts the runner needs Accessibility (System Settings → Privacy & Security) for the move to work.

## Self-test

`python3 scripts/gui-smoke/run_smoke.py --self-test` checks the preflight stops and the path-based cleanup with no engine.

## After a run

Nothing started by the run should remain. Cleanup finds leftovers by the throwaway home path in their command line (`/tmp/mlxc-smoke-*`), never by process name, so another task's `mlx-serve` is left alone. If a run was killed hard, check `pgrep -fl "mlxc-smoke"` and quit those processes by pid.
