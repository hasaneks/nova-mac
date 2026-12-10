#!/usr/bin/env python3
"""Behavior tests for the agent hook's conversation title. Run: python3 scripts/test_nova_agent_hook.py"""
import importlib.util
import json
import os
import shutil
import sys
import tempfile
import time
import unittest

_spec = importlib.util.spec_from_file_location("nova_agent_hook", os.path.join(os.path.dirname(os.path.abspath(__file__)), "nova_agent_hook.py"))
hook = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(hook)


class PromptTitleTests(unittest.TestCase):
    def test_plain_first_line(self):
        self.assertEqual(hook.prompt_title("\n  Fix the notch   layout \nmore"), "Fix the notch layout")

    def test_system_reminder_block_is_skipped(self):
        prompt = "<system-reminder>\nIgnore me\nand me\n</system-reminder>\nRename the widget"
        self.assertEqual(hook.prompt_title(prompt), "Rename the widget")

    def test_self_standing_artifact_context_line_is_skipped(self):
        prompt = '<artifact-view-context id="abc" path="/x">\nShorten the labels'
        self.assertEqual(hook.prompt_title(prompt), "Shorten the labels")

    def test_multiline_opening_tag_is_skipped(self):
        prompt = '<artifact-view-context\n  id="abc"\n  url="https://example.invalid">\nTidy the card'
        self.assertEqual(hook.prompt_title(prompt), "Tidy the card")

    def test_command_and_ide_tags_are_skipped(self):
        prompt = ("<command-name>/review</command-name>\n<command-message>review</command-message>\n"
                  "<ide_selection>let x = 1</ide_selection>\n<ide_opened_file>The user opened a.swift</ide_opened_file>\nCheck the hook")
        self.assertEqual(hook.prompt_title(prompt), "Check the hook")

    def test_pasted_content_block_is_skipped(self):
        prompt = '<pasted_content name="log.txt">\nline one\nline two\n</pasted_content>\nWhy does this fail?'
        self.assertEqual(hook.prompt_title(prompt), "Why does this fail?")

    def test_generic_paired_block_and_text_after_it(self):
        self.assertEqual(hook.prompt_title("<context a=\"1\">secret</context> Ship it"), "Ship it")

    def test_code_fence_is_skipped(self):
        prompt = "```swift\nlet value = 1\n```\nExplain this code"
        self.assertEqual(hook.prompt_title(prompt), "Explain this code")

    def test_slash_command_line_is_skipped(self):
        self.assertEqual(hook.prompt_title("/compact\nSummarize progress"), "Summarize progress")

    def test_inline_tag_is_removed_from_text(self):
        self.assertEqual(hook.prompt_title("Center the <div> please"), "Center the please")

    def test_only_harness_content_yields_nothing(self):
        self.assertIsNone(hook.prompt_title("<system-reminder>x</system-reminder>\n/clear\n```\ncode\n```"))
        self.assertIsNone(hook.prompt_title(None))

    def test_length_limit(self):
        self.assertEqual(len(hook.prompt_title("a" * 200)), 60)

    def test_comparison_is_not_a_tag(self):
        self.assertEqual(hook.prompt_title("Is 3 < 5 here?"), "Is 3 < 5 here?")


class ObserverTitleTests(unittest.TestCase):
    def setUp(self):
        self.directory = os.path.realpath(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.directory, True)

    def record(self):
        names = [name for name in os.listdir(self.directory) if name.endswith(".json") and name != hook.ACTIVITY_FILE]
        self.assertEqual(len(names), 1)
        with open(os.path.join(self.directory, names[0])) as source:
            return json.load(source)

    def submit(self, prompt):
        hook.observer("claude", {"hook_event_name": "UserPromptSubmit", "session_id": "s1", "cwd": "/tmp/proj", "prompt": prompt},
                      self.directory, include_project=True)

    def test_next_prompt_sets_title_when_first_yields_nothing(self):
        self.submit("<system-reminder>only context</system-reminder>")
        self.assertNotIn("title", self.record())
        self.submit("Real request\nwith details")
        self.assertEqual(self.record()["title"], "Real request")
        self.submit("A later prompt")
        self.assertEqual(self.record()["title"], "Real request")

    def test_stored_tag_title_is_replaced(self):
        self.submit("First")
        path = os.path.join(self.directory, [n for n in os.listdir(self.directory) if n.endswith(".json") and n != hook.ACTIVITY_FILE][0])
        record = self.record()
        record["title"] = "<artifact-view-context id=\"1\">"
        record["updatedAt"] -= 5
        with open(path, "w") as target:
            json.dump(record, target)
        os.chmod(path, 0o600)
        self.submit("Second request")
        self.assertEqual(self.record()["title"], "Second request")

    def test_turn_start_is_kept_until_the_next_prompt(self):
        self.submit("Go")
        started = self.record()["turnStartedAt"]
        hook.observer("claude", {"hook_event_name": "Stop", "session_id": "s1"}, self.directory, include_project=True)
        record = self.record()
        self.assertEqual(record["state"], "completed")
        self.assertEqual(record["turnStartedAt"], started)

    def test_title_needs_opt_in(self):
        hook.observer("claude", {"hook_event_name": "UserPromptSubmit", "session_id": "s2", "prompt": "Hello"}, self.directory)
        self.assertNotIn("title", self.record())


class SessionLifecycleTests(unittest.TestCase):
    def setUp(self):
        self.directory = os.path.realpath(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.directory, True)

    def send(self, event, session, **extra):
        hook.observer("claude", dict({"hook_event_name": event, "session_id": session}, **extra), self.directory)

    def path(self, session):
        import hashlib
        return os.path.join(self.directory, "claude-" + hashlib.sha256(("claude:" + session).encode()).hexdigest() + ".json")

    def state(self, session):
        with open(self.path(session)) as source:
            return json.load(source)["state"]

    def age(self, session, seconds):
        path = self.path(session)
        with open(path) as source:
            record = json.load(source)
        record["updatedAt"] -= seconds
        record["activityUpdatedAt"] -= seconds
        with open(path, "w") as target:
            json.dump(record, target)
        os.chmod(path, 0o600)
        stamp = os.stat(path).st_mtime - seconds
        os.utime(path, (stamp, stamp))

    def test_start_and_interrupt_read_as_ready_and_end_as_ended(self):
        self.send("SessionStart", "a")
        self.assertEqual(self.state("a"), "idle")
        self.send("UserPromptSubmit", "a", prompt="Go")
        self.send("PostToolUseFailure", "a", is_interrupt=True)
        self.assertEqual(self.state("a"), "idle")
        self.send("Stop", "a")
        self.assertEqual(self.state("a"), "completed")
        self.send("SessionEnd", "a")
        self.assertEqual(self.state("a"), "ended")
        hook.observer("claude", {"hook_event_name": "StatusLine", "session_id": "a"}, self.directory, statusline=True)
        self.assertEqual(self.state("a"), "ended")

    def test_ended_record_is_removed_after_retention_by_a_session_event(self):
        self.send("SessionEnd", "old")
        self.send("SessionStart", "ready")
        self.age("old", hook.ENDED_RETENTION + 5)
        self.age("ready", hook.ENDED_RETENTION + 5)
        self.send("PreToolUse", "busy", tool_name="Bash")
        self.assertTrue(os.path.exists(self.path("old")))  # tool events skip the sweep
        self.send("UserPromptSubmit", "busy", prompt="Next")
        self.assertFalse(os.path.exists(self.path("old")))
        self.assertTrue(os.path.exists(self.path("ready")))

    def test_recent_ended_record_is_kept(self):
        self.send("SessionEnd", "fresh")
        self.send("SessionStart", "other")
        self.assertEqual(self.state("fresh"), "ended")

    def test_resumed_session_leaves_ended(self):
        self.send("SessionEnd", "r")
        self.age("r", 2)
        self.send("SessionStart", "r")
        self.assertEqual(self.state("r"), "idle")


class AwaitingInputTests(unittest.TestCase):
    setUp, path, state = SessionLifecycleTests.setUp, SessionLifecycleTests.path, SessionLifecycleTests.state

    def send(self, event, session, environment=None, **extra):
        hook.observer("claude", dict({"hook_event_name": event, "session_id": session}, **extra), self.directory,
                      environment={} if environment is None else environment)

    def record(self, session):
        with open(self.path(session)) as source:
            return json.load(source)

    def test_question_and_plan_tools_wait_for_input_until_answered(self):
        for tool in ("AskUserQuestion", "ExitPlanMode"):
            self.send("UserPromptSubmit", "q", prompt="Go")
            self.send("PreToolUse", "q", tool_name=tool, tool_use_id=tool, tool_input={})
            self.assertEqual(self.state("q"), "awaitingInput")
            self.send("Notification", "q", notification_type="permission_prompt")
            self.assertEqual(self.state("q"), "awaitingInput")
            self.send("PostToolUse", "q", tool_name=tool, tool_use_id=tool, tool_input={})
            self.assertEqual(self.state("q"), "working")
        self.send("PreToolUse", "q", tool_name="Bash", tool_input={"command": "ls"})
        self.assertEqual(self.state("q"), "working")
        self.send("Notification", "q", notification_type="permission_prompt")
        self.assertEqual(self.state("q"), "awaitingApproval")

    def test_elicitation_dialog_waits_for_input(self):
        self.send("UserPromptSubmit", "e", prompt="Go")
        self.send("Notification", "e", notification_type="elicitation_dialog")
        self.assertEqual(self.state("e"), "awaitingInput")

    def test_idle_prompt_quiets_an_interrupted_turn_only(self):
        self.send("UserPromptSubmit", "i", prompt="Go")
        self.send("PreToolUse", "i", tool_name="Bash", tool_input={"command": "sleep"})
        self.send("Notification", "i", notification_type="idle_prompt")
        self.assertEqual(self.state("i"), "idle")
        self.send("UserPromptSubmit", "i", prompt="Ask")
        self.send("PreToolUse", "i", tool_name="AskUserQuestion", tool_input={})
        self.send("Notification", "i", notification_type="idle_prompt")
        self.assertEqual(self.state("i"), "idle")
        for state_event, expected in (("Stop", "completed"), ("PermissionRequest", "awaitingApproval")):
            self.send("UserPromptSubmit", "i", prompt="Next")
            self.send(state_event, "i", tool_name="Bash", tool_input={})
            before = self.record("i")
            self.send("Notification", "i", notification_type="idle_prompt")
            self.assertEqual(self.record("i"), before)
            self.assertEqual(before["state"], expected)

    def test_idle_prompt_without_record_and_other_notices_are_ignored(self):
        self.send("Notification", "none", notification_type="idle_prompt")
        self.assertFalse(os.path.exists(self.path("none")))
        self.send("UserPromptSubmit", "n", prompt="Go")
        self.send("Notification", "n", notification_type="auth_success")
        self.assertEqual(self.record("n")["event"], "UserPromptSubmit")

    def test_open_ref_only_from_claude_desktop_and_kept(self):
        desktop = {"__CFBundleIdentifier": "com.anthropic.claudefordesktop", "CLAUDE_CODE_HOST_SESSION_ID": "local_a75378d5-9152-4e72"}
        self.send("SessionStart", "o", environment=desktop)
        self.assertEqual(self.record("o")["openRef"], "local_a75378d5-9152-4e72")
        self.send("UserPromptSubmit", "o", prompt="Go", environment={"TERM_PROGRAM": "iTerm.app"})
        self.assertEqual(self.record("o")["openRef"], "local_a75378d5-9152-4e72")
        for environment in ({"__CFBundleIdentifier": "com.googlecode.iterm2", "CLAUDE_CODE_HOST_SESSION_ID": "local_abc"},
                            dict(desktop, CLAUDE_CODE_HOST_SESSION_ID="local_" + "a" * 65),
                            dict(desktop, CLAUDE_CODE_HOST_SESSION_ID="local_../x"),
                            dict(desktop, CLAUDE_CODE_HOST_SESSION_ID="local_\u0131"),
                            dict(desktop, CLAUDE_CODE_HOST_SESSION_ID="cse_abc")):
            self.send("SessionStart", "p", environment=environment)
            self.assertNotIn("openRef", self.record("p"))
        hook.observer("codex", {"hook_event_name": "SessionStart", "session_id": "c"}, self.directory, environment=desktop)
        name = [n for n in os.listdir(self.directory) if n.startswith("codex-")][0]
        with open(os.path.join(self.directory, name)) as source:
            self.assertNotIn("openRef", json.load(source))

    def test_full_folder_still_records_known_sessions_and_sweeps(self):
        self.send("UserPromptSubmit", "known", prompt="Go")
        for index in range(150):
            with open(os.path.join(self.directory, "note-%03d.txt" % index), "w") as target:
                target.write("x")
        for index in range(hook.MAX_RECORDS):
            path = os.path.join(self.directory, "claude-%064x.json" % index)
            with open(path, "w") as target:
                target.write("{}")
            os.chmod(path, 0o600)
        self.send("Stop", "known")
        self.assertEqual(self.state("known"), "completed")
        self.send("SessionStart", "new")
        self.assertFalse(os.path.exists(self.path("new")))
        old = time.time() - 2 * 86400
        for index in range(hook.MAX_RECORDS):
            os.utime(os.path.join(self.directory, "claude-%064x.json" % index), (old, old))
        self.send("SessionStart", "new")
        self.assertEqual(self.state("new"), "idle")

    def test_stale_temporary_files_are_removed(self):
        stale = os.path.join(self.directory, "." + "a" * 32 + ".tmp")
        fresh = os.path.join(self.directory, "." + "b" * 32 + ".tmp")
        other = os.path.join(self.directory, ".keep.tmp")
        for path in (stale, fresh, other):
            with open(path, "w") as target:
                target.write("x")
        old = time.time() - hook.TEMPORARY_RETENTION - 60
        for path in (stale, other):
            os.utime(path, (old, old))
        self.send("PreToolUse", "t", tool_name="Read", tool_input={})
        self.assertFalse(os.path.exists(stale))
        self.assertTrue(os.path.exists(fresh))
        self.assertTrue(os.path.exists(other))


class CarriedUsageTests(unittest.TestCase):
    def test_reset_window_is_dropped_and_read_time_kept(self):
        usage = {"contextUsedPercent": 20, "fiveHourUsedPercent": 41, "sevenDayUsedPercent": 70,
                 "fiveHourResetsAt": 900, "sevenDayResetsAt": 5000, "updatedAt": 500}
        carried = hook.sanitized_previous_usage(usage, 1000)
        self.assertIsNone(carried["fiveHourUsedPercent"])
        self.assertIsNone(carried["fiveHourResetsAt"])
        self.assertEqual(carried["sevenDayUsedPercent"], 70)
        self.assertEqual(carried["updatedAt"], 500)

    def test_hook_event_keeps_status_line_read_time(self):
        directory = os.path.realpath(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, directory, True)
        hook.observer("claude", {"session_id": "u", "rate_limits": {"five_hour": {"used_percentage": 41, "resets_at": 4e9}}}, directory, statusline=True)
        name = [n for n in os.listdir(directory) if n.endswith(".json") and n != hook.ACTIVITY_FILE][0]
        with open(os.path.join(directory, name)) as source:
            read_at = json.load(source)["usage"]["updatedAt"]
        hook.observer("claude", {"hook_event_name": "UserPromptSubmit", "session_id": "u", "prompt": "x"}, directory)
        with open(os.path.join(directory, name)) as source:
            usage = json.load(source)["usage"]
        self.assertEqual(usage["updatedAt"], read_at)
        self.assertEqual(usage["fiveHourUsedPercent"], 41)


class RecordingTestCase(unittest.TestCase):
    def setUp(self):
        self.directory = os.path.realpath(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.directory, True)

    def record(self, provider):
        names = [name for name in os.listdir(self.directory) if name.startswith(provider + "-") and name.endswith(".json")]
        self.assertEqual(len(names), 1)
        with open(os.path.join(self.directory, names[0])) as source:
            return json.load(source)

    def raw(self):
        text = ""
        for name in os.listdir(self.directory):
            if name.endswith(".json"):
                with open(os.path.join(self.directory, name)) as source:
                    text += source.read()
        return text


class TaskStepTests(RecordingTestCase):
    def send(self, event, **extra):
        hook.observer("claude", dict({"hook_event_name": event, "session_id": "steps", "cwd": "/Users/x/proj"}, **extra),
                      self.directory, include_project=True)

    def test_pre_and_post_tool_build_named_steps_without_paths_or_arguments(self):
        self.send("UserPromptSubmit", prompt="Go")
        self.send("PreToolUse", tool_name="Edit", tool_use_id="t1", tool_input={"file_path": "/Users/x/proj/Sources/Hero.swift", "old_string": "secret-old", "new_string": "secret-new"})
        self.send("PostToolUse", tool_name="Edit", tool_use_id="t1", tool_input={"file_path": "/Users/x/proj/Sources/Hero.swift"})
        self.send("PreToolUse", tool_name="Bash", tool_use_id="t2", tool_input={"command": "FOO=1 /usr/bin/swift build --product private-target"})
        steps = self.record("claude")["steps"]
        self.assertEqual([(s["kind"], s.get("name")) for s in steps], [("edit", "Hero.swift"), ("run", "swift")])
        self.assertIn("duration", steps[0])
        self.assertNotIn("duration", steps[1])
        self.assertEqual(len(steps[1]["ref"]), 16)
        raw = self.raw()
        for secret in ("Sources/", "/Users/x", "secret-old", "secret-new", "build", "private-target", "FOO", "t2"):
            self.assertNotIn(secret, raw.replace("\"label\":\"proj\"", ""))

    def test_post_failure_marks_the_step_and_last_five_are_kept(self):
        self.send("UserPromptSubmit", prompt="Go")
        for index in range(7):
            self.send("PreToolUse", tool_name="Read", tool_use_id="r%d" % index, tool_input={"file_path": "/a/f%d.txt" % index})
        self.send("PostToolUseFailure", tool_name="Read", tool_use_id="r6", tool_input={"file_path": "/a/f6.txt"})
        steps = self.record("claude")["steps"]
        self.assertEqual(len(steps), hook.MAX_STEPS)
        self.assertEqual(steps[0]["name"], "f2.txt")
        self.assertTrue(steps[-1]["failed"])

    def test_next_prompt_clears_steps_and_stop_keeps_them(self):
        self.send("UserPromptSubmit", prompt="Go")
        self.send("PreToolUse", tool_name="Grep", tool_use_id="g", tool_input={"pattern": "private-pattern"})
        self.send("Stop")
        record = self.record("claude")
        self.assertEqual(record["steps"][0]["kind"], "search")
        self.assertNotIn("name", record["steps"][0])
        self.assertNotIn("private-pattern", self.raw())
        self.send("UserPromptSubmit", prompt="Again")
        self.assertNotIn("steps", self.record("claude"))

    def test_codex_patch_names_the_file_only(self):
        hook.observer("codex", {"hook_event_name": "PreToolUse", "session_id": "c", "tool_name": "apply_patch",
                                "tool_input": {"command": "*** Begin Patch\n*** Update File: src/app/main.rs\n@@\n-secret\n+value\n"}}, self.directory)
        step = self.record("codex")["steps"][0]
        self.assertEqual((step["kind"], step["name"]), ("edit", "main.rs"))
        self.assertNotIn("secret", self.raw())

    def test_command_word_rejects_odd_tokens(self):
        self.assertEqual(hook.command_word("npm run test"), "npm")
        self.assertEqual(hook.command_word(["git", "status"]), "git")
        self.assertIsNone(hook.command_word("$(curl evil)"))
        self.assertIsNone(hook.command_word("   "))


class CursorMappingTests(RecordingTestCase):
    def send(self, event, **extra):
        payload = dict({"hook_event_name": event, "conversation_id": "conv-1", "workspace_roots": ["/Users/x/site"],
                        "user_email": "private@example.invalid", "transcript_path": "/private/transcript"}, **extra)
        hook.observer("cursor", payload, self.directory, include_project=True)

    def test_events_map_to_shared_states(self):
        self.assertEqual(hook.canonical_event("cursor", {"hook_event_name": "afterShellExecution"}), "PostToolUse")
        self.assertEqual(hook.canonical_event("cursor", {"hook_event_name": "stop", "status": "error"}), "StopFailure")
        self.assertEqual(hook.canonical_event("cursor", {"hook_event_name": "stop", "status": "aborted"}), "Interrupt")
        self.assertEqual(hook.canonical_event("cursor", {"hook_event_name": "stop", "status": "completed"}), "Stop")
        self.assertIsNone(hook.canonical_event("cursor", {"hook_event_name": "beforeReadFile"}))

    def test_session_turn_shell_and_edit_steps(self):
        self.send("sessionStart", session_id="conv-1")
        record = self.record("cursor")
        self.assertEqual((record["state"], record["label"]), ("idle", "site"))
        self.send("afterFileEdit", file_path="/Users/x/site/app/page.tsx", edits=[{"old_string": "secret-a", "new_string": "secret-b"}])
        self.send("postToolUse", tool_name="Write", tool_input={"file_path": "/Users/x/site/app/page.tsx"}, tool_output="secret-out", duration=40)
        self.send("afterShellExecution", command="pnpm test --filter private", output="secret-output", duration=4200)
        record = self.record("cursor")
        self.assertEqual(record["state"], "working")
        self.assertIn("turnStartedAt", record)
        self.assertEqual([(s["kind"], s.get("name")) for s in record["steps"]], [("edit", "page.tsx"), ("run", "pnpm")])
        self.assertAlmostEqual(record["steps"][1]["duration"], 4.2)
        self.assertEqual(record["tool"], "shell")
        self.send("stop", status="completed", loop_count=0)
        self.assertEqual(self.record("cursor")["state"], "completed")
        self.send("sessionEnd", session_id="conv-1", reason="user", duration_ms=10)
        self.assertEqual(self.record("cursor")["state"], "ended")
        for secret in ("secret", "private", "/Users/x", "--filter"):
            self.assertNotIn(secret, self.raw())

    def test_reply_is_neutral_json(self):
        self.assertEqual(hook.reply("cursor", None), "{}")
        self.assertIsNone(hook.reply("claude", None))


class AntigravityMappingTests(RecordingTestCase):
    def send(self, event, **extra):
        payload = dict({"conversationId": "ag-1", "workspacePaths": ["/Users/x/notes-app"], "transcriptPath": "/private/t"}, **extra)
        hook.observer("antigravity", payload, self.directory, include_project=True, native_event=event)

    def test_arguments_name_the_event(self):
        self.assertEqual(hook.parse_arguments(["antigravity", "--event", "PreToolUse", "--project-label"]),
                         ("antigravity", {"--project-label"}, "PreToolUse"))
        self.assertIsNone(hook.parse_arguments(["antigravity", "--event", "Unknown"]))
        self.assertIsNone(hook.parse_arguments(["antigravity", "--event"]))
        self.assertIsNone(hook.parse_arguments(["other"]))

    def test_steps_pair_by_step_index_and_errors_fail(self):
        self.send("SessionStart")
        self.send("PreToolUse", toolCall={"name": "run_command", "args": {"CommandLine": "npm run build -- secret", "Cwd": "/Users/x/notes-app"}}, stepIdx=3)
        record = self.record("antigravity")
        self.assertEqual(record["state"], "working")
        self.assertEqual(record["steps"][0]["name"], "npm")
        self.assertNotIn("duration", record["steps"][0])
        self.send("PostToolUse", toolCall={"name": "run_command", "args": {"CommandLine": "npm run build -- secret"}}, stepIdx=3, error="")
        self.send("PreToolUse", toolCall={"name": "view_file", "args": '{"AbsolutePath": "/Users/x/notes-app/README.md"}'}, stepIdx=4)
        self.send("PostToolUse", toolCall={"name": "view_file", "args": {}}, stepIdx=4, error="not found")
        steps = self.record("antigravity")["steps"]
        self.assertEqual([(s["kind"], s.get("name"), s.get("failed", False)) for s in steps], [("run", "npm", False), ("read", "README.md", True)])
        self.assertIn("duration", steps[0])
        self.send("Stop", executionNum=1, terminationReason="done", fullyIdle=False)
        self.assertEqual(self.record("antigravity")["state"], "working")
        self.send("Stop", executionNum=1, terminationReason="done", fullyIdle=True)
        self.assertEqual(self.record("antigravity")["state"], "completed")
        self.assertEqual(self.record("antigravity")["label"], "notes-app")
        for secret in ("secret", "/Users/x", "private"):
            self.assertNotIn(secret, self.raw())

    def test_replies_defer_to_antigravity_policy(self):
        self.assertEqual(json.loads(hook.reply("antigravity", "PreToolUse")), {"decision": "allow"})
        self.assertEqual(json.loads(hook.reply("antigravity", "Stop")), {"decision": "allow"})
        self.assertEqual(json.loads(hook.reply("antigravity", "PostToolUse")), {})

    def test_cli_replies_even_when_input_is_unusable(self):
        import subprocess
        script = os.path.join(os.path.dirname(os.path.abspath(__file__)), "nova_agent_hook.py")
        for arguments, expected in ((["antigravity", "--event", "PreToolUse"], '{"decision":"allow"}\n'),
                                    (["cursor"], "{}\n"), (["claude"], "")):
            result = subprocess.run([sys.executable, "-I", script] + arguments, input=b"not json", capture_output=True)
            self.assertEqual((result.returncode, result.stdout.decode(), result.stderr), (0, expected, b""))


class HostAppTests(unittest.TestCase):
    def test_bundle_identifier_wins(self):
        self.assertEqual(hook.host_app("claude", {"__CFBundleIdentifier": "com.googlecode.iterm2", "TERM_PROGRAM": "Apple_Terminal"}),
                         "com.googlecode.iterm2")

    def test_term_program_maps_known_terminals(self):
        self.assertEqual(hook.host_app("claude", {"TERM_PROGRAM": "Apple_Terminal"}), "com.apple.Terminal")
        self.assertEqual(hook.host_app("codex", {"TERM_PROGRAM": "ghostty"}), "com.mitchellh.ghostty")
        self.assertEqual(hook.host_app("claude", {"TERM_PROGRAM": "WarpTerminal"}), "dev.warp.Warp-Stable")

    def test_unknown_or_unsafe_values_are_ignored(self):
        self.assertIsNone(hook.host_app("claude", {"TERM_PROGRAM": "tmux"}))
        self.assertIsNone(hook.host_app("claude", {"__CFBundleIdentifier": "../../etc", "TERM_PROGRAM": "screen"}))
        self.assertIsNone(hook.host_app("claude", {"__CFBundleIdentifier": "com.limoncreatif.nova"}))
        self.assertIsNone(hook.host_app("claude", {"__CFBundleIdentifier": "a." + "b" * 120}))

    def test_cursor_defaults_to_its_editor(self):
        self.assertEqual(hook.host_app("cursor", {}), "com.todesktop.230313mzl4w4u92")


class StatusLineParsingTests(unittest.TestCase):
    def test_model_name(self):
        self.assertEqual(hook.model_name({"model": {"id": "claude-opus-4", "display_name": "Opus 4.1"}}), "Opus 4.1")
        self.assertEqual(hook.model_name({"model": "gpt-5-codex"}), "gpt-5-codex")
        self.assertIsNone(hook.model_name({"model": "<b>x</b>"}))
        self.assertIsNone(hook.model_name({"model": 3}))
        self.assertEqual(len(hook.model_name({"model": "m" * 90})), 40)

    def test_tokens_sum_input_and_output(self):
        self.assertEqual(hook.status_tokens({"context_window": {"total_input_tokens": 1200, "total_output_tokens": 300}}), 1500)
        self.assertIsNone(hook.status_tokens({"context_window": {"used_percentage": 12}}))
        self.assertEqual(hook.status_tokens({"context_window": {"total_input_tokens": True, "total_output_tokens": 5}}), 5)


class ActivityTests(RecordingTestCase):
    def activity(self):
        path = os.path.join(self.directory, hook.ACTIVITY_FILE)
        self.assertEqual(os.stat(path).st_mode & 0o777, 0o600)
        with open(path) as source:
            return json.load(source)

    def today(self, provider="claude"):
        return self.activity()["days"][time.strftime("%Y-%m-%d")][provider]

    def send(self, event, statusline=False, **extra):
        hook.observer("claude", dict({"hook_event_name": event, "session_id": "act", "cwd": "/Users/x/proj"}, **extra),
                      self.directory, statusline=statusline, include_project=True, environment={"TERM_PROGRAM": "Apple_Terminal"})

    def test_turns_steps_and_minutes_are_counted_without_content(self):
        self.send("SessionStart")
        self.send("UserPromptSubmit", prompt="secret plan")
        self.send("PreToolUse", tool_name="Bash", tool_input={"command": "swift build secret"}, tool_use_id="t1")
        self.send("PostToolUse", tool_name="Bash", tool_input={"command": "swift build secret"}, tool_use_id="t1")
        self.send("PreToolUse", tool_name="Read", tool_input={"file_path": "/Users/x/proj/a.swift"}, tool_use_id="t2")
        self.send("Stop")
        totals = self.today()
        self.assertEqual((totals["turns"], totals["steps"], totals["failures"]), (1, 2, 0))
        self.assertIn(totals["minutes"], (1, 2))
        self.assertEqual(self.record("claude")["app"], "com.apple.Terminal")
        with open(os.path.join(self.directory, hook.ACTIVITY_FILE)) as source:
            text = source.read()
        for secret in ("secret", "/Users/x", "proj", "a.swift", "swift"):
            self.assertNotIn(secret, text)

    def test_status_line_adds_cost_and_token_growth_only(self):
        self.send("SessionStart", source="startup")
        self.send("UserPromptSubmit", prompt="go")
        self.send("StatusLine", statusline=True, model={"display_name": "Opus"}, cost={"total_cost_usd": 0.5},
                  context_window={"total_input_tokens": 1000, "total_output_tokens": 200, "used_percentage": 10})
        self.send("StatusLine", statusline=True, cost={"total_cost_usd": 0.75},
                  context_window={"total_input_tokens": 1500, "total_output_tokens": 300})
        self.send("StatusLine", statusline=True, cost={"total_cost_usd": 0.75},
                  context_window={"total_input_tokens": 1500, "total_output_tokens": 300})
        totals = self.today()
        self.assertAlmostEqual(totals["costUSD"], 0.75)
        self.assertEqual(totals["tokens"], 1800)
        self.assertEqual(totals["turns"], 1)
        record = self.record("claude")
        self.assertEqual((record["model"], record["tokens"]), ("Opus", 1800))

    def test_failure_is_counted(self):
        self.send("UserPromptSubmit", prompt="go")
        self.send("StopFailure")
        self.assertEqual(self.today()["failures"], 1)

    def test_minutes_count_once_per_minute(self):
        activity = {}
        for second in (0, 10, 59, 60, 61, 200):
            activity = hook.update_activity(activity, "codex", 1_700_000_000 - 1_700_000_000 % 60 + second)
        day = next(iter(activity["days"].values()))
        self.assertEqual(day["codex"]["minutes"], 3)

    def test_days_are_bounded(self):
        activity = {"schemaVersion": 1, "days": {"2020-01-%02d" % (i % 28 + 1) if i < 28 else "2021-%02d-%02d" % (i // 28 % 12 + 1, i % 28 + 1): {"claude": {"turns": 1}} for i in range(500)}}
        activity["days"].update({"2019-%02d-%02d" % (m, d): {"claude": {"turns": 1}} for m in range(1, 13) for d in range(1, 29)})
        updated = hook.update_activity(activity, "claude", time.time())
        self.assertLessEqual(len(updated["days"]), hook.ACTIVITY_DAYS)
        self.assertIn(time.strftime("%Y-%m-%d"), updated["days"])

    def status(self, cost, tokens):
        self.send("StatusLine", statusline=True, cost={"total_cost_usd": cost},
                  context_window={"total_input_tokens": tokens - 500, "total_output_tokens": 500})

    def remove_record(self):
        for name in os.listdir(self.directory):
            if name.startswith("claude-"):
                os.unlink(os.path.join(self.directory, name))

    def test_resumed_session_after_its_record_expired_adds_only_growth(self):
        self.send("SessionStart", source="startup")
        self.status(7.0, 1500)
        self.assertEqual((self.today()["costUSD"], self.today()["tokens"]), (7.0, 1500))
        self.remove_record()
        self.send("SessionStart", source="resume")
        self.status(7.2, 1600)
        totals = self.today()
        self.assertAlmostEqual(totals["costUSD"], 7.2)
        self.assertEqual(totals["tokens"], 1600)

    def test_reading_without_session_start_after_expiry_adds_only_growth(self):
        self.send("SessionStart", source="startup")
        self.status(7.0, 1500)
        self.remove_record()
        self.status(7.2, 1600)
        self.assertAlmostEqual(self.today()["costUSD"], 7.2)
        self.assertEqual(self.today()["tokens"], 1600)

    def test_first_reading_of_an_unknown_session_sets_the_baseline(self):
        self.status(3.0, 1000)
        self.assertNotIn("costUSD", self.activity()["days"].get(time.strftime("%Y-%m-%d"), {}).get("claude", {}))
        self.status(3.5, 1050)
        self.assertAlmostEqual(self.today()["costUSD"], 0.5)
        self.assertEqual(self.today()["tokens"], 50)

    def test_lower_reading_rebaselines_without_growth(self):
        self.send("SessionStart", source="startup")
        self.status(2.0, 900)
        self.send("SessionStart", source="clear")
        self.status(0.1, 600)
        self.status(0.3, 700)
        self.assertAlmostEqual(self.today()["costUSD"], 2.2)
        self.assertEqual(self.today()["tokens"], 1000)

    def test_session_baselines_expire_after_seven_days(self):
        now = time.time()
        sessions = {"a" * 64: {"c": 1.0, "t": 5, "at": now - 8 * 86400}, "b" * 64: {"c": 2.0, "at": now - 86400}, "bad": {"at": now}}
        self.assertEqual(list(hook.sanitized_sessions(sessions, now)), ["b" * 64])

    def test_session_events_do_not_count_active_minutes(self):
        self.send("SessionStart", source="startup")
        self.send("Notification", notification_type="permission_prompt")
        self.send("SessionEnd")
        self.assertEqual(self.today()["minutes"], 0)
        self.send("PreToolUse", tool_name="Read", tool_input={}, tool_use_id="m1")
        self.assertEqual(self.today()["minutes"], 1)

    def test_unreadable_activity_file_is_not_overwritten(self):
        path = os.path.join(self.directory, hook.ACTIVITY_FILE)
        for content, mode in ((b"{not json", 0o600), (b'{"schemaVersion":2,"days":{}}', 0o600), (b'{"schemaVersion":1,"days":{}}', 0o644)):
            with open(path, "wb") as target:
                target.write(content)
            os.chmod(path, mode)
            self.send("UserPromptSubmit", prompt="go")
            with open(path, "rb") as source:
                self.assertEqual(source.read(), content)

    def test_parallel_tool_events_are_all_counted(self):
        runs, width = 5, 10
        self.send("UserPromptSubmit", prompt="go")
        for run in range(runs):
            ready_read, ready_write = os.pipe()
            children = []
            for index in range(width):
                pid = os.fork()
                if pid == 0:
                    code = 1
                    try:
                        os.close(ready_write)
                        os.read(ready_read, 1)
                        self.send("PreToolUse", tool_name="Read", tool_input={"file_path": "/a/f.txt"}, tool_use_id="p%d-%d" % (run, index))
                        code = 0
                    finally:
                        os._exit(code)
                children.append(pid)
            os.close(ready_read)
            os.close(ready_write)
            statuses = [os.waitpid(pid, 0)[1] for pid in children]
            self.assertEqual(statuses, [0] * width)
        self.assertEqual(self.today()["steps"], runs * width)


class TimeZoneTests(unittest.TestCase):
    def test_exported_tz_is_ignored(self):
        import subprocess
        saved = os.environ.get("TZ")
        environment = {key: value for key, value in os.environ.items() if key != "TZ"}
        system = subprocess.run([sys.executable, "-I", "-c", "import time; print(time.timezone)"], env=environment,
                                capture_output=True, text=True).stdout.strip()
        try:
            os.environ["TZ"] = "Pacific/Kiritimati" if system != "-50400" else "Pacific/Pago_Pago"
            time.tzset()
            hook.use_system_time_zone()
            self.assertNotIn("TZ", os.environ)
            self.assertEqual(str(time.timezone), system)
        finally:
            if saved is None:
                os.environ.pop("TZ", None)
            else:
                os.environ["TZ"] = saved
            time.tzset()


if __name__ == "__main__":
    unittest.main()
