#!/usr/bin/python3
"""GUI smoke runner (D50, plan U3): run the UI tests against the real app and engine in a throwaway home.

    run_smoke.py --models DIR --model-id ORG/NAME [--agent-models DIR --agent-model-id ORG/NAME] [--out DIR] [--timeout SECONDS]
    run_smoke.py --self-test

`--models` is a directory holding model folders as `ORG/NAME` (the app's `Models/Weights` layout). The model is
symlinked into a throwaway home, never copied. The UI test runner is sandboxed, so this script owns everything that
touches the file system: preflight, the home, cleanup, restoring the real preferences and exporting screenshots
(`docs/lld/gui-smoke.md`).

Exit codes: 0 a test ran to completion and passed; 1 the run started and failed (build, hang, test, or the real library
or preferences changed); 2 NOT RUN (a preflight stop, or a test that skipped itself), never a pass.

Run it from an Eval cell; see README.md.
"""
import argparse
import datetime
import fcntl
import json
import os
import plistlib
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
DEFAULT_PROJECT = "MLXCreate.xcodeproj"
DEFAULT_SCHEME = "MLXCreate"
DEFAULT_TEST_TARGET = "MLXCreateUITests"
APP_EXECUTABLE = "mlx-create"
MODEL_MARKERS = ("config.json", "model_index.json")
DEFAULT_TIMEOUT = 1800
HOME_PREFIX = "mlxc-smoke-"
EXIT_PASS, EXIT_FAIL, EXIT_NOT_RUN = 0, 1, 2


class NotRun(Exception):
    """A preflight stop. The run did not happen, so it must never read as a pass."""


class RunFailed(Exception):
    """The run started and then failed (a build, a hang, a test): exit 1, with the evidence on disk, never NOT RUN."""


class PrefsBackupError(Exception):
    """The real preferences could neither be backed up nor positively established as absent."""


# --- preflight ---------------------------------------------------------------------------------------------------


def running_app_pids():
    """Pids of running mlx-create apps. Matched by executable name: this is a preflight check, never a kill."""
    output = subprocess.run(["ps", "-axo", "pid=,comm="], capture_output=True, text=True, check=True).stdout
    pids = []
    for line in output.splitlines():
        pid, _, command = line.strip().partition(" ")
        if os.path.basename(command.strip()) == APP_EXECUTABLE:
            pids.append(int(pid))
    return pids


def developer_mode_enabled():
    tool = "/usr/sbin/DevToolsSecurity"
    if not os.path.exists(tool):
        return False
    result = subprocess.run([tool, "-status"], capture_output=True, text=True)
    return "enabled" in (result.stdout + result.stderr).lower()


def validate_model_id(model_id, flag):
    """The two path components of ORG/NAME, or NotRun. `.` and `..` are not safe names: the id becomes a
    symlink destination inside the throwaway home, so it must never be able to climb out of it."""
    parts = model_id.split("/")
    if len(parts) != 2 or any(not re.fullmatch(r"[A-Za-z0-9._-]+", part) or part in (".", "..") for part in parts):
        raise NotRun(f"{flag} must look like ORG/NAME, got {model_id!r}")
    return parts


def model_folder_for(models, model_id, flag):
    """The ORG/NAME folder under `models`, or NotRun with the reason."""
    parts = validate_model_id(model_id, flag)
    folder = os.path.join(os.path.abspath(models), *parts)
    if not os.path.isdir(folder):
        raise NotRun(f"model folder missing: {folder}")
    if not any(os.path.isfile(os.path.join(folder, name)) for name in MODEL_MARKERS):
        raise NotRun(f"{folder} has neither config.json nor model_index.json: not a model folder")
    return folder


def preflight(models, model_id, agent_models=None, agent_model_id=None, running=running_app_pids, developer_mode=developer_mode_enabled):
    """Returns (model folder, agent folder or None), or raises NotRun with the reason. Each preflight stop has its own message."""
    if not models or not model_id:
        raise NotRun("no model configured: pass --models DIR and --model-id ORG/NAME")
    folder = model_folder_for(models, model_id, "--model-id")
    agent_folder = None
    if agent_model_id:
        if not agent_models:
            raise NotRun("--agent-model-id needs --agent-models DIR, the directory holding the agent pack")
        agent_folder = model_folder_for(agent_models, agent_model_id, "--agent-model-id")
    pids = running()
    if pids:
        raise NotRun(f"mlx-create is running (pid {', '.join(map(str, pids))}); quit it first, a UI test launch would take over its window")
    if not developer_mode():
        raise NotRun("Developer Mode is off: run `sudo DevToolsSecurity -enable` once (it needs an admin password)")
    return folder, agent_folder


# --- throwaway home and cleanup ----------------------------------------------------------------------------------


def extra_folder_for(models, model_id):
    """The folder for an --extra-model-id: ORG/NAME under the models dir, falling back to a flat NAME folder,
    which is how a hand-placed install lies. The symlink into the home always lands at ORG/NAME. The flat fallback
    exists only for an already valid id; a malformed id is refused before its last component can be trusted."""
    validate_model_id(model_id, "--extra-model-id")
    try:
        return model_folder_for(models, model_id, "--extra-model-id")
    except NotRun:
        flat = os.path.join(os.path.abspath(models), model_id.split("/")[-1])
        if os.path.isdir(flat) and any(os.path.isfile(os.path.join(flat, name)) for name in MODEL_MARKERS):
            return flat
        raise NotRun(f"--extra-model-id {model_id}: neither {model_id} nor {model_id.split('/')[-1]} is a model folder under {models}")


def link_model(weights_root, model_folder, model_id):
    """Link `model_folder` at ORG/NAME under `weights_root`, proving the destination stays inside that root first."""
    parts = validate_model_id(model_id, "--model-id")
    parent = os.path.join(weights_root, *parts[:-1])
    os.makedirs(parent, exist_ok=True)
    root_real = os.path.realpath(weights_root)
    parent_real = os.path.realpath(parent)
    destination = os.path.join(parent_real, parts[-1])
    if os.path.commonpath([root_real, parent_real]) != root_real or os.path.dirname(destination) != parent_real:
        raise RuntimeError(f"model link destination escapes the throwaway home: {destination}")
    os.symlink(model_folder, destination)


def make_home(model_folder, model_id, agent_folder=None, agent_model_id=None, extras=None):
    """A fresh home whose library holds only the model, as a symlink. Created here: the test runner cannot."""
    home = tempfile.mkdtemp(prefix=HOME_PREFIX, dir="/tmp")
    weights_root = os.path.join(home, "Library", "Application Support", "mlx-create", "Models", "Weights")
    link_model(weights_root, model_folder, model_id)
    if agent_folder and agent_model_id:
        link_model(weights_root, agent_folder, agent_model_id)
    for extra_folder, extra_id in extras or []:
        if extra_id == model_id:
            continue
        link_model(weights_root, extra_folder, extra_id)
    return home


def processes_mentioning(path):
    """(pid, args) of every process whose command line contains `path`, except this one and its ancestors."""
    skip = set()
    pid = os.getpid()
    ppids = {}
    listing = subprocess.run(["ps", "-axo", "pid=,ppid=,args="], capture_output=True, text=True, check=True).stdout
    entries = []
    for line in listing.splitlines():
        parts = line.strip().split(None, 2)
        if len(parts) < 2:
            continue
        entries.append((int(parts[0]), parts[2] if len(parts) > 2 else ""))
        ppids[int(parts[0])] = int(parts[1])
    while pid in ppids and pid not in skip:
        skip.add(pid)
        pid = ppids[pid]
    return [(p, args) for p, args in entries if p not in skip and path in args]


def kill_processes_mentioning(path, grace=5.0):
    """Cleanup (KTD9): by the home path in the command line, never by process name, so another task's mlx-serve lives."""
    found = processes_mentioning(path)
    for pid, _ in found:
        _signal(pid, signal.SIGTERM)
    deadline = time.time() + grace
    while time.time() < deadline and processes_mentioning(path):
        time.sleep(0.2)
    for pid, _ in processes_mentioning(path):
        _signal(pid, signal.SIGKILL)
    return [pid for pid, _ in found]


def _signal(pid, sig):
    try:
        os.kill(pid, sig)
    except ProcessLookupError:
        pass


def remove_home(home):
    """rmtree unlinks the model symlink and never follows it. The prefix check keeps a bad path from deleting anything else."""
    if os.path.basename(home).startswith(HOME_PREFIX) and os.path.dirname(os.path.realpath(home)) in ("/tmp", "/private/tmp"):
        shutil.rmtree(home, ignore_errors=True)


# --- the developer's real state ----------------------------------------------------------------------------------
# CFFIXED_USER_HOME redirects the library, models and engine, but not UserDefaults.standard, which cfprefsd keys to the real
# user (docs/lld/gui-smoke.md section 4). So the runner snapshots the real preferences and restores whatever the app wrote,
# and it fingerprints the real library to prove a run never touched it.

PREFS_DOMAIN = "com.fearless.mlx-create"
REAL_LIBRARY = os.path.join(os.path.expanduser("~"), "Library", "Application Support", "mlx-create")
DEFAULTS_FLAGS = {str: "-string", bool: "-bool", int: "-int", float: "-float"}


def domain_positively_absent(domain):
    """True only when `defaults read` positively says the domain is absent. Any other answer is not proof."""
    result = subprocess.run(["defaults", "read", domain], capture_output=True)
    return result.returncode != 0 and b"not found" in result.stderr.lower()


def snapshot_prefs(path, domain=PREFS_DOMAIN):
    """Export the whole domain to `path`; returns False only when absence is positively established, so the restore
    can delete whatever the run created. An export, read or parse failure raises instead: it is never evidence of a
    fresh install. `defaults export` keeps every value type exactly, which the per-key rewrite could not."""
    if domain_positively_absent(domain):
        return False
    probe = subprocess.run(["defaults", "read", domain], capture_output=True)
    if probe.returncode != 0:
        raise PrefsBackupError(f"could not read the {domain} preferences before the run: {probe.stderr.decode(errors='replace').strip()}")
    result = subprocess.run(["defaults", "export", domain, path], capture_output=True)
    if result.returncode != 0:
        raise PrefsBackupError(f"could not export the {domain} preferences before the run: {result.stderr.decode(errors='replace').strip()}")
    try:
        with open(path, "rb") as handle:
            plistlib.load(handle)
    except Exception as error:
        raise PrefsBackupError(f"the exported {domain} preferences at {path} are unreadable: {error}") from error
    return True


def real_prefs(domain=PREFS_DOMAIN):
    result = subprocess.run(["defaults", "export", domain, "-"], capture_output=True)
    if result.returncode != 0 or not result.stdout.strip():
        return {}
    try:
        return plistlib.loads(result.stdout)
    except Exception:
        return {}


def restore_prefs(snapshot_path, had_domain, domain=PREFS_DOMAIN):
    """Put the whole domain back as the snapshot had it, keys and value types exactly. The domain is deleted first so
    keys the run added cannot survive the import. Run it after the app is dead: a live app rewrites its keys.
    Delete-only cleanup is allowed solely for a positively verified absent domain, and even that verifies the absence
    afterwards rather than reporting a failed delete as a restore."""
    deleted = subprocess.run(["defaults", "delete", domain], capture_output=True)
    if not had_domain:
        if deleted.returncode != 0 and b"not found" not in deleted.stderr.lower():
            return False
        return domain_positively_absent(domain)
    if deleted.returncode != 0:
        return False
    return subprocess.run(["defaults", "import", domain, snapshot_path], capture_output=True).returncode == 0


def library_fingerprint(root=REAL_LIBRARY):
    """{relative path: (size, mtime_ns)} for everything under `root` except Engine/ (a stray engine logs there).

    lstat only: symlinks are never followed, and no file is opened."""
    entries = {}
    if not os.path.isdir(root):
        return entries
    for directory, dirs, files in os.walk(root):
        relative = os.path.relpath(directory, root)
        if relative == ".":
            dirs[:] = [name for name in dirs if name != "Engine"]
        for name in files + dirs:
            try:
                info = os.lstat(os.path.join(directory, name))
            except OSError:
                continue
            entries[os.path.normpath(os.path.join(relative, name))] = (info.st_size, info.st_mtime_ns)
    return entries


def changed_paths(before, after):
    return sorted(path for path in set(before) | set(after) if before.get(path) != after.get(path))


# --- window placement --------------------------------------------------------------------------------------------


def builtin_display_bounds():
    """(x, y, width, height) of the built-in display in the global top-left-origin space, or None when none is active.

    CoreGraphics through ctypes: an AppleScript or `system_profiler` answer would not say which display is built in."""
    import ctypes

    class CGRect(ctypes.Structure):
        _fields_ = [("x", ctypes.c_double), ("y", ctypes.c_double), ("w", ctypes.c_double), ("h", ctypes.c_double)]

    core = ctypes.CDLL("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics")
    core.CGDisplayBounds.restype = CGRect
    core.CGDisplayBounds.argtypes = [ctypes.c_uint32]
    core.CGDisplayIsBuiltin.argtypes = [ctypes.c_uint32]
    ids = (ctypes.c_uint32 * 16)()
    count = ctypes.c_uint32(0)
    if core.CGGetActiveDisplayList(16, ids, ctypes.byref(count)) != 0:
        return None
    for display in list(ids)[: count.value]:
        if core.CGDisplayIsBuiltin(display):
            rect = core.CGDisplayBounds(display)
            return (rect.x, rect.y, rect.w, rect.h)
    return None


def move_window_script(pid, x, y):
    """AppleScript that moves window 1 of the process with this unix id, and prints `moved` once it did."""
    return (
        'tell application "System Events"\n'
        f"  set matches to (every process whose unix id is {pid})\n"
        '  if (count of matches) is 0 then return "no process"\n'
        "  tell item 1 of matches\n"
        '    if (count of windows) is 0 then return "no window"\n'
        f"    set position of window 1 to {{{int(x)}, {int(y)}}}\n"
        "  end tell\n"
        'end tell\n'
        'return "moved"'
    )


class WindowPinner(threading.Thread):
    """Moves each throwaway home's app window onto the built-in display as soon as it exists.

    macOS opens the window on whichever display it likes, and a window on an external display made XCUITest's
    `window.screenshot()` fail. XCUITest cannot move a window (a title-bar drag leaves the frame unchanged), and the test runner
    is sandboxed, so this runs here, in the runner, through System Events. The app is found by the throwaway home in its command
    line and by its bundle path, never by name alone (the engine child carries the home too). Each home has its own launch —
    the Chat flow relaunches the app with a different home — so every home's window gets its own move."""

    def __init__(self, homes, bounds):
        super().__init__(daemon=True)
        self.homes, self.bounds = list(homes), bounds
        self.stop_event = threading.Event()
        self.moved = set()

    def run(self):
        x, y, _, _ = self.bounds
        while not self.stop_event.wait(0.4) and self.moved != set(self.homes):
            for home in self.homes:
                if home in self.moved:
                    continue
                apps = [pid for pid, args in processes_mentioning(home) if ".app/Contents/MacOS/" in args]
                for pid in apps[:1]:
                    done = subprocess.run(["osascript", "-e", move_window_script(pid, x + 60, y + 60)], capture_output=True, text=True)
                    if done.stdout.strip() == "moved":
                        self.moved.add(home)

    def stop(self):
        self.stop_event.set()
        self.join(timeout=10)


# --- run ---------------------------------------------------------------------------------------------------------


def terminate_process_group(process, grace=2.0):
    """Terminate and reap a process group started with `start_new_session`, escalating to SIGKILL when needed."""
    try:
        os.killpg(process.pid, signal.SIGTERM)
    except ProcessLookupError:
        pass
    try:
        process.wait(timeout=grace)
        return
    except subprocess.TimeoutExpired:
        pass
    try:
        os.killpg(process.pid, signal.SIGKILL)
    except ProcessLookupError:
        pass
    process.wait()


def run_logged(command, log_path, env=None, timeout=None, cwd=REPO):
    """Run `command` from `cwd`, writing all output to `log_path`. A timeout or interruption kills the process group."""
    with open(log_path, "ab") as log:
        process = subprocess.Popen(command, cwd=cwd, env=env, stdout=log, stderr=subprocess.STDOUT, start_new_session=True)
        try:
            return process.wait(timeout=timeout)
        except subprocess.TimeoutExpired:
            terminate_process_group(process, grace=0)
            raise RunFailed(f"timed out after {timeout}s running {' '.join(command[:3])} …; see {log_path}") from None
        except BaseException:
            # Ctrl-C unwinds through preference restoration in the outer finally. The build must be dead and reaped
            # before then: a still-running xcodebuild could launch the test app after the real domain was restored.
            terminate_process_group(process)
            raise


def export_screenshots(result_bundle, out_dir):
    """Export the attachments from the .xcresult. Step screenshots (PNG) land in screenshots/, named by their step label;
    everything else (the screen recording, XCTest's own snapshots and hierarchy dumps) lands in attachments/.

    Returns the screenshot paths in time order, or [] when the bundle has nothing to export."""
    raw = os.path.join(out_dir, "raw")
    try:
        subprocess.run(["xcrun", "xcresulttool", "export", "attachments", "--path", result_bundle, "--output-path", raw],
                       capture_output=True, check=True)
        with open(os.path.join(raw, "manifest.json"), encoding="utf-8") as handle:
            manifest = json.load(handle)
    except (subprocess.CalledProcessError, OSError, ValueError) as error:
        print(f"could not export the evidence from {result_bundle}: {error}")
        return []
    items = [a for test in manifest for a in test.get("attachments", [])]
    items.sort(key=lambda a: a.get("timestamp", 0))
    shots = os.path.join(out_dir, "screenshots")
    extras = os.path.join(out_dir, "attachments")
    os.makedirs(shots, exist_ok=True)
    os.makedirs(extras, exist_ok=True)
    exported = []
    for index, item in enumerate(items, 1):
        ext = os.path.splitext(item["exportedFileName"])[1]
        stem = item["suggestedHumanReadableName"].removesuffix(ext)
        stem = re.sub(r"_\d+_[0-9A-Fa-f-]{36}$", "", stem).replace("/", "-")
        source = os.path.join(raw, item["exportedFileName"])
        if ext == ".png" and re.match(r"\d\d ", stem):
            target = os.path.join(shots, f"{stem}{ext}")
            exported.append(target)
        else:
            target = os.path.join(extras, f"{index:03d}-{stem}{ext}")
        shutil.move(source, target)
    shutil.rmtree(raw, ignore_errors=True)
    return exported


def test_summary(result_bundle):
    """The result bundle's test summary as a dict, or None when it cannot be read."""
    if not os.path.isdir(result_bundle):
        return None
    result = subprocess.run(["xcrun", "xcresulttool", "get", "test-results", "summary", "--path", result_bundle],
                            capture_output=True, text=True)
    if result.returncode != 0:
        return None
    try:
        return json.loads(result.stdout)
    except ValueError:
        return None


def classify(status, summary):
    """(exit code, message). The exit status alone is not trusted: XCTest counts a skipped test as a pass, and the UI test
    skips itself when its TEST_RUNNER_ variables do not arrive. Only a test that ran to completion is a pass."""
    if status != 0:
        return EXIT_FAIL, f"xcodebuild exited {status}"
    if summary is None:
        return EXIT_FAIL, "xcodebuild exited 0 but its result bundle cannot be read, so no pass can be claimed"
    passed, failed, skipped = summary.get("passedTests", 0), summary.get("failedTests", 0), summary.get("skippedTests", 0)
    if failed:
        return EXIT_FAIL, f"{failed} test(s) failed"
    if skipped or passed < 1:
        return EXIT_NOT_RUN, f"no test ran to completion ({passed} passed, {skipped} skipped); the UI test skips itself when it is not started by this runner"
    return EXIT_PASS, f"{passed} test(s) passed"


def fmt_seconds(seconds):
    return f"{seconds:.0f}s"


def acquire_run_lock(lock_path):
    """An exclusive non-blocking flock on the run-lock file, held by the returned open file object for as long as it
    lives. Two overlapping XCUITest sessions fight over focus and fail each other's steps, so a second run is NOT RUN."""
    os.makedirs(os.path.dirname(lock_path), exist_ok=True)
    handle = open(lock_path, "w")
    try:
        fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        handle.close()
        raise NotRun(f"another gui-smoke run is in progress (the lock {lock_path} is held)") from None
    return handle


def smoke_session_processes(scan=processes_mentioning):
    """(pid, argv) pairs of processes launched by a gui-smoke run — they carry -MLXCSmokeHome in argv — excluding this one."""
    return [(pid, args) for pid, args in scan("-MLXCSmokeHome") if pid != os.getpid()]


def run_lock_path(domain=PREFS_DOMAIN):
    """The per-user lock shared by every checkout of this app domain. Sibling worktrees share one display and one real
    preferences domain, so a lock inside either repository would let their runs overlap."""
    safe = re.sub(r"[^A-Za-z0-9._-]+", "-", domain)
    return os.path.join(os.path.expanduser("~"), "Library", "Caches", "mlx-create", f"gui-smoke-{safe}.lock")


def run(args):
    started = time.time()
    lock = acquire_run_lock(run_lock_path())
    try:
        if smoke_session_processes():
            raise NotRun("a process carrying -MLXCSmokeHome is alive, so a gui-smoke run is still in progress; let it finish or kill it")
        return run_locked(args, started)
    finally:
        lock.close()


def run_locked(args, started):
    model_folder, agent_folder = preflight(
        args.models, args.model_id, agent_models=args.agent_models, agent_model_id=args.agent_model_id)
    project_dir = os.path.abspath(args.project_dir)
    if not os.path.isdir(project_dir):
        raise NotRun(f"project directory missing: {project_dir}")
    stamp = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
    out_dir = os.path.abspath(args.out or os.path.join(project_dir, "build", "gui-smoke", stamp))
    os.makedirs(out_dir, exist_ok=True)
    log_path = os.path.join(out_dir, "xcodebuild.log")
    result_bundle = os.path.join(out_dir, "result.xcresult")
    phases = {}
    prefs_snapshot = os.path.join(out_dir, "prefs-before.plist")
    try:
        had_domain = snapshot_prefs(prefs_snapshot)
    except PrefsBackupError as error:
        raise NotRun(f"the real preferences cannot be protected, so the app will not launch: {error}") from error
    library_before = library_fingerprint()
    bounds = builtin_display_bounds()
    if bounds is None:
        raise NotRun("no built-in display is active (lid closed?): the run is pinned to the laptop's own screen")
    extras = [(extra_folder_for(args.models, extra), extra) for extra in args.extra_model_id]
    home = make_home(model_folder, args.model_id, agent_folder, args.agent_model_id, extras=extras)
    # The Chat flow launches on its own home: a Canvas image in a shared home would outrank the test's seeded
    # history as the conversation's implicit referent (the newest-image fallback), so the flows never share one.
    chat_home = make_home(model_folder, args.model_id, agent_folder, args.agent_model_id, extras=extras) if args.agent_model_id else None
    code = EXIT_FAIL
    try:
        try:
            mark = time.time()
            if run_logged(["xcodegen", "generate"], log_path, timeout=300, cwd=project_dir) != 0:
                raise RunFailed(f"xcodegen generate failed; see {log_path}")
            phases["generate"] = time.time() - mark

            mark = time.time()
            env = dict(os.environ, TEST_RUNNER_MLXC_SMOKE_HOME=home, TEST_RUNNER_MLXC_SMOKE_MODEL_ID=args.model_id)
            if args.agent_model_id:
                env["TEST_RUNNER_MLXC_SMOKE_AGENT_MODEL_ID"] = args.agent_model_id
                env["TEST_RUNNER_MLXC_SMOKE_CHAT_HOME"] = chat_home
            # Without --agent-model-id only the Canvas flow runs: the Chat test would skip itself, and a skipped test
            # counts as NOT RUN. With it the whole target runs — Canvas first, then the Chat flow.
            only = args.test_target if args.agent_model_id else f"{args.test_target}/SmokeTests/testGenerateThenRestore"
            pinner = WindowPinner([home] + ([chat_home] if chat_home else []), bounds)
            pinner.start()
            try:
                status = run_logged(
                    ["xcodebuild", "-project", args.project, "-scheme", args.scheme, "-configuration", "Debug", "-derivedDataPath", "build",
                     "-destination", "platform=macOS", "-resultBundlePath", result_bundle, f"-only-testing:{only}", "test"],
                    log_path, env=env, timeout=args.timeout, cwd=project_dir)
            finally:
                pinner.stop()
            phases["build+test"] = time.time() - mark

            mark = time.time()
            shots = export_screenshots(result_bundle, out_dir) if os.path.isdir(result_bundle) else []
            phases["export"] = time.time() - mark

            summary = test_summary(result_bundle)
            code, message = classify(status, summary)
            if code == EXIT_FAIL:
                report = (summary or {}).get("testFailures", [])
                if not report:
                    print(f"FAILED before any test result was recorded ({message}); see {log_path}")
                for failure in report:
                    print(f"FAILED {failure.get('testName', '?')}: {failure.get('failureText', '')}")
                if shots:
                    print(f"last screenshot: {shots[-1]}")
            print({EXIT_PASS: "PASSED", EXIT_FAIL: "FAILED", EXIT_NOT_RUN: "NOT RUN"}[code] + f": {message}; {len(shots)} screenshots in {os.path.join(out_dir, 'screenshots')}")
        except RunFailed as error:
            code = EXIT_FAIL
            print(f"FAILED: {error}")
    finally:
        mark = time.time()
        killed = kill_processes_mentioning(home)
        if chat_home:
            killed += kill_processes_mentioning(chat_home)
            remove_home(chat_home)
        remove_home(home)
        phases["cleanup"] = time.time() - mark
        if killed:
            print(f"cleanup stopped {len(killed)} leftover process(es) that carried {home}")
        if restore_prefs(prefs_snapshot, had_domain):
            print(f"restored the whole {PREFS_DOMAIN} preferences domain from the pre-run snapshot")
        else:
            print(f"COULD NOT restore {PREFS_DOMAIN}: re-import it with `defaults import {PREFS_DOMAIN} {prefs_snapshot}`")
            code = EXIT_FAIL
        touched = changed_paths(library_before, library_fingerprint())
        if touched:
            print(f"FAILED: the real library changed during the run ({len(touched)} path(s), first: {', '.join(touched[:5])}); isolation did not hold")
            code = EXIT_FAIL
        print("phases: " + ", ".join(f"{name} {fmt_seconds(value)}" for name, value in phases.items()) + f"; total {fmt_seconds(time.time() - started)}")
    return code


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--project-dir", default=REPO, help="repository whose project and evidence build/ tree the run uses (default: this runner's repo)")
    parser.add_argument("--project", default=DEFAULT_PROJECT, help=f"xcodeproj name inside --project-dir (default: {DEFAULT_PROJECT})")
    parser.add_argument("--scheme", default=DEFAULT_SCHEME, help=f"scheme to test (default: {DEFAULT_SCHEME})")
    parser.add_argument("--test-target", default=DEFAULT_TEST_TARGET, help=f"UI test target (default: {DEFAULT_TEST_TARGET})")
    parser.add_argument("--models", help="directory holding model folders as ORG/NAME")
    parser.add_argument("--model-id", help="ORG/NAME of the model to generate with")
    parser.add_argument("--agent-model-id", help="ORG/NAME of the agent LLM pack; enables the Chat flow")
    parser.add_argument("--agent-models", help="directory holding the agent pack, linked into Weights like --models")
    parser.add_argument("--extra-model-id", action="append", default=[],
                        help="ORG/NAME of another catalog model to link into the homes; repeatable. The folder is ORG/NAME under --models, or a flat NAME folder there (a hand-placed install). Linking every catalog image model keeps the chat agent from picking one that is missing")
    parser.add_argument("--out", help="evidence directory (default build/gui-smoke/<timestamp>)")
    parser.add_argument("--timeout", type=int, default=DEFAULT_TIMEOUT, help="seconds allowed for build and tests")
    parser.add_argument("--self-test", action="store_true", help="check the preflight stops and cleanup, no engine needed")
    args = parser.parse_args()
    if args.self_test:
        sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
        from smoke_selftest import self_test
        return self_test(os.path.abspath(__file__))
    try:
        return run(args)
    except NotRun as error:
        print(f"NOT RUN: {error}")
        return EXIT_NOT_RUN


if __name__ == "__main__":
    sys.exit(main())
