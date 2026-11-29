"""The gui-smoke runner's no-engine self-test, extracted from run_smoke.py under the per-file size budget.
Run as `run_smoke.py --self-test`; never alone."""

import os
import subprocess
import sys
import tempfile
import time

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
    real_prefs,
    remove_home,
    restore_prefs,
)

def self_test(run_smoke_file):
    """The no-engine logic: preflight stops and cleanup. The live path is proven by the UI flows themselves."""
    failures_ = []

    def check(name, condition):
        print(("ok   " if condition else "FAIL ") + name)
        if not condition:
            failures_.append(name)

    def refusal(models, model_id, agent_models=None, agent_model_id=None, running=lambda: [], developer_mode=lambda: True):
        try:
            preflight(models, model_id, agent_models=agent_models, agent_model_id=agent_model_id,
                      running=running, developer_mode=developer_mode)
        except NotRun as error:
            return str(error)
        return None

    with tempfile.TemporaryDirectory() as scratch:
        folder = os.path.join(scratch, "Org", "Name")
        os.makedirs(folder)
        check("no model configured is refused", "no model configured" in (refusal(None, None) or ""))
        check("malformed model id is refused", "ORG/NAME" in (refusal(scratch, "nope") or ""))
        check("missing model folder is refused", "model folder missing" in (refusal(scratch, "Org/Absent") or ""))
        check("folder without config.json or model_index.json is refused", "not a model folder" in (refusal(scratch, "Org/Name") or ""))
        with open(os.path.join(folder, "config.json"), "w", encoding="utf-8") as handle:
            handle.write("{}")
        check("running mlx-create is refused", "mlx-create is running" in (refusal(scratch, "Org/Name", running=lambda: [4242]) or ""))
        check("Developer Mode off is refused", "Developer Mode" in (refusal(scratch, "Org/Name", developer_mode=lambda: False) or ""))
        check("a valid setup passes preflight", refusal(scratch, "Org/Name") is None)
        check("--agent-model-id without --agent-models is refused", "--agent-models" in (refusal(scratch, "Org/Name", agent_model_id="Org/Agent") or ""))
        check("malformed agent id is refused", "ORG/NAME" in (refusal(scratch, "Org/Name", agent_models=scratch, agent_model_id="nope") or ""))
        check("missing agent folder is refused", "model folder missing" in (refusal(scratch, "Org/Name", agent_models=scratch, agent_model_id="Org/Absent") or ""))
        check("a valid agent setup passes preflight", refusal(scratch, "Org/Name", agent_models=scratch, agent_model_id="Org/Name") is None)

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
            check("a missing extra id is refused", False)
        except NotRun as error:
            check("a missing extra id is refused", "--extra-model-id" in str(error))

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
            prefs = real_prefs(domain)
            subprocess.run(["defaults", "write", domain, "lastUsedModelID", "-string", "Org/Other"], check=True)
            subprocess.run(["defaults", "delete", domain, "queuePaused"], check=True)
            subprocess.run(["defaults", "write", domain, "dismissedQueueJobIDs", "-array"], check=True)
            subprocess.run(["defaults", "write", domain, "currentCollectionID", "-string", "ABC"], check=True)
            subprocess.run(["defaults", "write", domain, "NSWindow Frame x", "-string", "1 2 3 4"], check=True)
            restored, stuck = restore_prefs(prefs, domain)
            now = real_prefs(domain)
            check("preferences the app changed or added are restored", now.get("lastUsedModelID") == "Org/Name" and now.get("queuePaused") is True
                  and "currentCollectionID" not in now and not stuck and len(restored) == 4)
            check("a string-array preference the app emptied is restored", now.get("dismissedQueueJobIDs") == ["id-1", "id-2"])
            check("AppKit's own NS keys are left alone", now.get("NSWindow Frame x") == "1 2 3 4")
        finally:
            subprocess.run(["defaults", "delete", domain], capture_output=True)

        stopped = subprocess.run([sys.executable, os.path.abspath(run_smoke_file)], capture_output=True, text=True)
        check("the command exits 2 with NOT RUN when no model is configured", stopped.returncode == EXIT_NOT_RUN and "NOT RUN" in stopped.stdout)
    return 1 if failures_ else 0


