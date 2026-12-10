"""The gui-smoke runner's no-engine self-test, extracted from run_smoke.py under the per-file size budget.
Run as `run_smoke.py --self-test`; never alone."""

import os
import subprocess
import sys
import tempfile
import time

import run_smoke
from run_smoke import (
    EXIT_FAIL,
    EXIT_NOT_RUN,
    EXIT_PASS,
    NotRun,
    changed_paths,
    classify,
    extra_folder_for,
    kill_processes_mentioning,
    library_fingerprint,
    make_home,
    preflight,
    processes_mentioning,
    acquire_run_lock,
    real_prefs,
    PrefsBackupError,
    remove_home,
    restore_prefs,
    run_lock_path,
    terminate_process_group,
    smoke_session_processes,
    snapshot_prefs,
)

def self_test(run_smoke_file):
    """The no-engine logic: preflight stops and cleanup. The live path is proven by the UI flows themselves."""
    failures_ = []

    def check(name, condition):
        print(("ok   " if condition else "FAIL ") + name)
        if not condition:
            failures_.append(name)

    def preflight_stop(models, model_id, agent_models=None, agent_model_id=None, running=lambda: [], developer_mode=lambda: True):
        try:
            preflight(models, model_id, agent_models=agent_models, agent_model_id=agent_model_id,
                      running=running, developer_mode=developer_mode)
        except NotRun as error:
            return str(error)
        return None

    with tempfile.TemporaryDirectory() as scratch:
        folder = os.path.join(scratch, "Org", "Name")
        os.makedirs(folder)
        check("no model configured stops preflight", "no model configured" in (preflight_stop(None, None) or ""))
        check("malformed model id stops preflight", "ORG/NAME" in (preflight_stop(scratch, "nope") or ""))
        check("missing model folder stops preflight", "model folder missing" in (preflight_stop(scratch, "Org/Absent") or ""))
        check("folder without config.json or model_index.json stops preflight", "not a model folder" in (preflight_stop(scratch, "Org/Name") or ""))
        with open(os.path.join(folder, "config.json"), "w", encoding="utf-8") as handle:
            handle.write("{}")
        check("running mlx-create stops preflight", "mlx-create is running" in (preflight_stop(scratch, "Org/Name", running=lambda: [4242]) or ""))
        check("Developer Mode off stops preflight", "Developer Mode" in (preflight_stop(scratch, "Org/Name", developer_mode=lambda: False) or ""))
        check("a valid setup passes preflight", preflight_stop(scratch, "Org/Name") is None)
        check("--agent-model-id without --agent-models stops preflight", "--agent-models" in (preflight_stop(scratch, "Org/Name", agent_model_id="Org/Agent") or ""))
        check("malformed agent id stops preflight", "ORG/NAME" in (preflight_stop(scratch, "Org/Name", agent_models=scratch, agent_model_id="nope") or ""))
        check("missing agent folder stops preflight", "model folder missing" in (preflight_stop(scratch, "Org/Name", agent_models=scratch, agent_model_id="Org/Absent") or ""))
        check("a valid agent setup passes preflight", preflight_stop(scratch, "Org/Name", agent_models=scratch, agent_model_id="Org/Name") is None)

        home = make_home(folder, "Org/Name")
        link = os.path.join(home, "Library", "Application Support", "mlx-create", "Models", "Weights", "Org", "Name")
        check("home links the model, not copies it", os.path.islink(link) and os.path.realpath(link) == os.path.realpath(folder))

        agent_home = make_home(folder, "Org/Name", folder, "Org/Agent")
        agent_link = os.path.join(agent_home, "Library", "Application Support", "mlx-create", "Models", "Weights", "Org", "Agent")
        check("home links the agent pack too", os.path.islink(agent_link) and os.path.realpath(agent_link) == os.path.realpath(folder))
        remove_home(agent_home)

        extra_home = make_home(folder, "Org/Name", extras=[(folder, "Org/Extra"), (folder, "Org/Name")])
        extra_link = os.path.join(extra_home, "Library", "Application Support", "mlx-create", "Models", "Weights", "Org", "Extra")
        check("home links an extra model at its ORG/NAME", os.path.islink(extra_link))
        check("the main model is not duplicated as an extra", len(os.listdir(os.path.dirname(extra_link))) == 2)
        remove_home(extra_home)
        flat = os.path.join(scratch, "Flat")
        os.makedirs(flat)
        with open(os.path.join(flat, "config.json"), "w", encoding="utf-8") as handle:
            handle.write("{}")
        check("an extra id resolves a flat hand-placed folder", extra_folder_for(scratch, "Org/Flat") == flat)
        try:
            extra_folder_for(scratch, "Org/Absent")
            check("a missing extra id stops preflight", False)
        except NotRun as error:
            check("a missing extra id stops preflight", "--extra-model-id" in str(error))
        for bad in ("../Flat", "Org/../Flat", "Org"):
            try:
                extra_folder_for(scratch, bad)
                check("a malformed extra id never reaches the flat fallback", False)
            except NotRun:
                check("a malformed extra id never reaches the flat fallback", True)

        sleeper = "import time; time.sleep(60)"
        ours = subprocess.Popen([sys.executable, "-c", sleeper, home])
        other = subprocess.Popen([sys.executable, "-c", sleeper, "/tmp/some-other-task-home"])
        try:
            time.sleep(0.5)
            found = {pid for pid, _ in processes_mentioning(home)}
            check("cleanup finds the process carrying the home path", ours.pid in found and other.pid not in found)
            kill_processes_mentioning(home, grace=2.0)
            time.sleep(0.3)
            check("cleanup stops the matched process", ours.poll() is not None)
            check("cleanup leaves an unrelated process alone", other.poll() is None)
        finally:
            for process in (ours, other):
                if process.poll() is None:
                    process.kill()
                process.wait()
        remove_home(home)
        check("home is removed", not os.path.exists(home))
        check("removing the home leaves the model in place", os.path.isfile(os.path.join(folder, "config.json")))
        check("remove_home ignores a path outside the throwaway prefix", (remove_home(scratch), os.path.isdir(scratch))[1])

        summary = {"passedTests": 1, "failedTests": 0, "skippedTests": 0}
        check("a passed test is a pass", classify(0, summary)[0] == EXIT_PASS)
        check("a skipped-only run is NOT RUN, never a pass", classify(0, {"passedTests": 0, "failedTests": 0, "skippedTests": 1})[0] == EXIT_NOT_RUN)
        check("a run with no test is NOT RUN", classify(0, {"passedTests": 0, "failedTests": 0, "skippedTests": 0})[0] == EXIT_NOT_RUN)
        check("a failed test is a failure", classify(0, {"passedTests": 0, "failedTests": 1, "skippedTests": 0})[0] == EXIT_FAIL)
        check("a non-zero xcodebuild is a failure", classify(65, summary)[0] == EXIT_FAIL)
        check("an unreadable result bundle is never a pass", classify(0, None)[0] == EXIT_FAIL)

        fresh = os.path.join(scratch, "library")
        os.makedirs(os.path.join(fresh, "Images"))
        os.makedirs(os.path.join(fresh, "Engine"))
        with open(os.path.join(fresh, "Images", "a.png"), "wb") as handle:
            handle.write(b"a")
        snapshot = library_fingerprint(fresh)
        check("an untouched library fingerprints the same", changed_paths(snapshot, library_fingerprint(fresh)) == [])
        with open(os.path.join(fresh, "Engine", "log.txt"), "w", encoding="utf-8") as handle:
            handle.write("engine log")
        check("Engine/ is not fingerprinted", changed_paths(snapshot, library_fingerprint(fresh)) == [])
        with open(os.path.join(fresh, "Images", "b.png"), "wb") as handle:
            handle.write(b"b")
        check("a new library file is detected", changed_paths(snapshot, library_fingerprint(fresh)) == ["Images", "Images/b.png"])

        domain = f"com.fearless.mlxc-smoke-selftest-{os.getpid()}"
        try:
            subprocess.run(["defaults", "write", domain, "lastUsedModelID", "-string", "Org/Name"], check=True)
            subprocess.run(["defaults", "write", domain, "queuePaused", "-bool", "TRUE"], check=True)
            subprocess.run(["defaults", "write", domain, "dismissedQueueJobIDs", "-array", "id-1", "id-2"], check=True)
            subprocess.run(["defaults", "write", domain, "seedHistory", "-dict", "a", "-int", "1"], check=True)
            snapshot = os.path.join(scratch, "prefs.plist")
            had = snapshot_prefs(snapshot, domain)
            subprocess.run(["defaults", "write", domain, "lastUsedModelID", "-string", "Org/Other"], check=True)
            subprocess.run(["defaults", "delete", domain, "queuePaused"], check=True)
            subprocess.run(["defaults", "write", domain, "dismissedQueueJobIDs", "-array"], check=True)
            subprocess.run(["defaults", "write", domain, "currentCollectionID", "-string", "ABC"], check=True)
            subprocess.run(["defaults", "write", domain, "NSWindow Frame x", "-string", "1 2 3 4"], check=True)
            restore_prefs(snapshot, had, domain)
            now = real_prefs(domain)
            check("the whole domain is restored, keys the run added or changed included", now.get("lastUsedModelID") == "Org/Name" and now.get("queuePaused") is True
                  and "currentCollectionID" not in now)
            check("a string-array preference the app emptied is restored", now.get("dismissedQueueJobIDs") == ["id-1", "id-2"])
            check("a dict preference survives the round-trip, which the per-key rewrite could not express", now.get("seedHistory") == {"a": 1})
            check("the whole domain means NS keys snap back too", "NSWindow Frame x" not in now)
            missing = os.path.join(scratch, "no-domain.plist")
            check("a missing domain snapshots as absent", snapshot_prefs(missing, domain + "-none") is False)
            real_run = run_smoke.subprocess.run
            def failing_run(*args, **kwargs):
                return subprocess.CompletedProcess(args[0], 1, stdout=b"", stderr=b"simulated defaults failure")
            try:
                run_smoke.subprocess.run = failing_run
                try:
                    snapshot_prefs(os.path.join(scratch, "failed.plist"), domain)
                    check("a failed preference backup raises instead of proving absence", False)
                except PrefsBackupError:
                    check("a failed preference backup raises instead of proving absence", True)
            finally:
                run_smoke.subprocess.run = real_run
        finally:
            subprocess.run(["defaults", "delete", domain], capture_output=True)

        lock_path = os.path.join(scratch, "gui-smoke", ".run.lock")
        check("the shared smoke lock lives outside any checkout", run_lock_path(domain) != lock_path and "Library/Caches/mlx-create" in run_lock_path(domain))
        check("the shared smoke lock is keyed by app domain", run_lock_path(domain) != run_lock_path(domain + "-other"))
        held = acquire_run_lock(lock_path)
        try:
            try:
                acquire_run_lock(lock_path)
                check("a second run stops preflight while the lock is held", False)
            except NotRun as error:
                check("a second run stops preflight while the lock is held", "in progress" in str(error))
        finally:
            held.close()
        again = acquire_run_lock(lock_path)
        again.close()
        check("the lock is free once the holder closes it", True)

        child = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(60)"], start_new_session=True)
        terminate_process_group(child, grace=0.2)
        check("an interrupted child process group is terminated and reaped", child.poll() is not None)

        smoker = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(60)", "-MLXCSmokeHome", "/tmp/selftest-home"])
        try:
            time.sleep(0.5)
            check("a process carrying -MLXCSmokeHome is detected", any(pid == smoker.pid for pid, _ in smoke_session_processes()))
        finally:
            smoker.kill()
            smoker.wait()
        time.sleep(0.3)
        check("no smoke process is detected once it exits", not smoke_session_processes())

        stopped = subprocess.run([sys.executable, os.path.abspath(run_smoke_file)], capture_output=True, text=True)
        check("the command exits 2 with NOT RUN when no model is configured", stopped.returncode == EXIT_NOT_RUN and "NOT RUN" in stopped.stdout)
    return 1 if failures_ else 0


