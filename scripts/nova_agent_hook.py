#!/usr/bin/env python3
"""Observe documented hook input without output or permission decisions."""
import fcntl
import hashlib
import json
import math
import os
import pwd
import re
import secrets
import stat
import sys
import time

MAX_INPUT = 65536
COMMON = {"SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PermissionRequest", "Stop", "SessionEnd"}
EVENTS = {"codex": COMMON | {"Interrupt"}, "claude": COMMON | {"PostToolUseFailure", "StopFailure", "PermissionDenied", "Notification", "StatusLine"},
          "cursor": {"SessionStart", "SessionEnd", "PreToolUse", "PostToolUse", "PostToolUseFailure", "AgentResponse", "Stop", "StopFailure", "Interrupt"},
          "antigravity": {"SessionStart", "PreToolUse", "PostToolUse", "PostToolUseFailure", "AgentResponse", "Stop", "StopFailure"}}
STATES = {"SessionStart": "idle", "SessionEnd": "ended", "Interrupt": "idle", "UserPromptSubmit": "working", "PreToolUse": "working", "PostToolUse": "working", "PostToolUseFailure": "working", "PermissionDenied": "working", "AgentResponse": "working", "PermissionRequest": "awaitingApproval", "Notification": "awaitingApproval", "Stop": "completed", "StopFailure": "failed"}
VALID_STATES = {"idle", "working", "awaitingApproval", "awaitingInput", "completed", "failed", "unknown", "ended"}
# Claude tools that pause the turn on the user's answer (a question, a plan to approve), not on a tool permission.
INPUT_TOOLS = {"AskUserQuestion", "ExitPlanMode"}
# Claude notices: a permission dialog, a question dialog, or the prompt waiting idle (an interrupted turn sends no Stop).
NOTIFICATION_TYPES = {"permission_prompt", "elicitation_dialog", "idle_prompt"}
LABELS = {"codex": "Codex", "claude": "Claude Code", "cursor": "Cursor", "antigravity": "Antigravity"}
# A closed session's record is kept briefly (Nova hides it at once), then removed by a later
# session-level event; tool events skip the sweep so they stay cheap. Other records expire after a day.
ENDED_RETENTION = 300
SWEEP_EVENTS = {"SessionStart", "SessionEnd", "UserPromptSubmit", "Stop", "Interrupt"}
RECORD_NAME = re.compile(r"(?:codex|claude|cursor|antigravity)-[a-f0-9]{64}\.json")
# write_private's temporary name; one left behind by a killed hook is removed after TEMPORARY_RETENTION.
TEMPORARY_NAME = re.compile(r"\.[a-f0-9]{32}\.tmp")
TEMPORARY_RETENTION = 600
# Entries looked at per event; beyond this the sweep waits for a later event and the event is still written.
MAX_SCAN = 1000
MAX_RECORDS = 100

# Native Cursor and Antigravity events in the shared vocabulary (mirrors AgentHookEvents in NovaCore).
CURSOR_EVENTS = {"sessionStart": "SessionStart", "sessionEnd": "SessionEnd", "preToolUse": "PreToolUse", "beforeShellExecution": "PreToolUse",
                 "postToolUse": "PostToolUse", "afterShellExecution": "PostToolUse", "afterFileEdit": "PostToolUse",
                 "postToolUseFailure": "PostToolUseFailure", "afterAgentResponse": "AgentResponse"}
ANTIGRAVITY_EVENTS = {"SessionStart", "PreToolUse", "PostToolUse", "Stop"}

# Tool names across Claude Code, Codex, Cursor and Antigravity (mirrors AgentToolCatalog in NovaCore).
TOOL_KINDS = {}
for _kind, _names in {
    "run": ("Bash", "PowerShell", "Shell", "shell", "run_command", "run_terminal_cmd", "exec_command", "local_shell"),
    "edit": ("Edit", "Write", "MultiEdit", "NotebookEdit", "apply_patch", "StrReplace", "Delete", "edit_file", "write_to_file",
             "replace_file_content", "multi_replace_file_content", "search_replace", "delete_file"),
    "read": ("Read", "NotebookRead", "read_file", "view_file", "view_file_outline", "view_code_item"),
    "search": ("Grep", "Glob", "LS", "grep_search", "find_by_name", "list_dir", "codebase_search", "file_search"),
    "web": ("WebFetch", "WebSearch", "read_url_content", "search_web", "web_search"),
    "agent": ("Task", "Agent"),
}.items():
    for _name in _names:
        TOOL_KINDS[_name] = _kind
TOOL_FIELD = {"run": "shell", "edit": "files", "read": "files", "mcp": "mcp"}
MAX_STEPS = 5
# Keys that may hold a file path or command in tool input; only a base name or the first word is kept.
PATH_KEYS = ("file_path", "path", "target_file", "TargetFile", "AbsolutePath", "notebook_path", "file")
COMMAND_KEYS = ("command", "CommandLine", "cmd")
PATCH_FILE = re.compile(r"^\*\*\* (?:Add|Update|Delete) File: (.+)$", re.M)
ENV_ASSIGNMENT = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*=")
COMMAND_WORD = re.compile(r"[A-Za-z0-9._+-]{1,32}")


# Terminals and editors announce themselves through TERM_PROGRAM; macOS also hands every app's children
# __CFBundleIdentifier. Only the bundle identifier is recorded, so Nova can bring that app to the front.
TERM_PROGRAM_APPS = {"Apple_Terminal": "com.apple.Terminal", "iTerm.app": "com.googlecode.iterm2", "WarpTerminal": "dev.warp.Warp-Stable",
                     "ghostty": "com.mitchellh.ghostty", "WezTerm": "com.github.wez.wezterm", "Hyper": "co.zeit.hyper",
                     "vscode": "com.microsoft.VSCode", "zed": "dev.zed.Zed", "Tabby": "org.tabby", "kitty": "net.kovidgoyal.kitty"}
PROVIDER_APPS = {"cursor": "com.todesktop.230313mzl4w4u92"}
BUNDLE_ID = re.compile(r"[A-Za-z0-9_-]{1,63}(?:\.[A-Za-z0-9_-]{1,63}){1,7}")
OWN_BUNDLES = {"com.limoncreatif.nova"}
# Claude desktop names its conversation to its hook children; Nova opens it with that id (Claude only).
CLAUDE_DESKTOP = "com.anthropic.claudefordesktop"
OPEN_REF = re.compile(r"local_[A-Za-z0-9-]{1,64}", re.ASCII)
# The daily aggregate beside the session records: counts per local day and tool, never prompts or paths.
ACTIVITY_FILE = "activity.json"
ACTIVITY_MAX = 262144
ACTIVITY_DAYS = 400
# Per-session cost/token baselines beside the daily counts: a resumed or expired session adds only its growth.
SESSION_BASELINE_DAYS = 7
SESSION_BASELINE_MAX = 200
# Only events that mean the agent is working count an active minute; session start/end and notices do not.
ACTIVE_EVENTS = {"UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure", "AgentResponse", "PermissionRequest"}
# load_activity's answer when activity.json exists but cannot be read safely: nothing is written over it.
UNREADABLE = None
MODEL_NAME = re.compile(r"[A-Za-z0-9][A-Za-z0-9 ._()+:-]{0,39}")


def host_app(provider, environment):
    """The bundle identifier of the app that runs the agent, or None."""
    bundle = environment.get("__CFBundleIdentifier")
    if isinstance(bundle, str) and len(bundle) <= 100 and BUNDLE_ID.fullmatch(bundle) and bundle not in OWN_BUNDLES:
        return bundle
    program = environment.get("TERM_PROGRAM")
    if isinstance(program, str) and program in TERM_PROGRAM_APPS:
        return TERM_PROGRAM_APPS[program]
    return PROVIDER_APPS.get(provider)


def open_ref(provider, environment):
    """Claude desktop's conversation id (`local_…`) when the hook runs inside Claude desktop, or None."""
    if provider != "claude" or environment.get("__CFBundleIdentifier") != CLAUDE_DESKTOP:
        return None
    value = environment.get("CLAUDE_CODE_HOST_SESSION_ID")
    return value if isinstance(value, str) and OPEN_REF.fullmatch(value) else None


def model_name(payload):
    """The model's display name from a status line (`model.display_name`) or hook input (`model`)."""
    value = payload.get("model")
    if isinstance(value, dict):
        value = value.get("display_name") or value.get("id")
    if not isinstance(value, str):
        return None
    value = " ".join(value.split())[:40].strip()
    return value if MODEL_NAME.fullmatch(value) else None


def counter(value, limit=10000000):
    return value if isinstance(value, int) and not isinstance(value, bool) and 0 <= value <= limit else 0


def status_tokens(payload):
    """Input + output tokens the status line reports for the whole session, or None."""
    context = payload.get("context_window")
    if not isinstance(context, dict):
        return None
    values = [context.get("total_input_tokens"), context.get("total_output_tokens")]
    if not any(isinstance(v, int) and not isinstance(v, bool) for v in values):
        return None
    return sum(counter(v, 10000000000) for v in values)


def load_activity(directory):
    """The stored aggregate, {} when there is none yet, or UNREADABLE when a file exists that must not be replaced
    (unsafe, oversize, unparsable or another schema): the next event would otherwise overwrite the history."""
    try:
        fd = os.open(ACTIVITY_FILE, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=directory)
    except FileNotFoundError:
        return {}
    except OSError:
        return UNREADABLE
    try:
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_nlink != 1 or info.st_size > ACTIVITY_MAX or info.st_mode & 0o077:
            return UNREADABLE
        with os.fdopen(fd, "rb", closefd=False) as source:
            value = json.loads(source.read(ACTIVITY_MAX + 1))
    except (OSError, ValueError):
        return UNREADABLE
    finally:
        os.close(fd)
    return value if isinstance(value, dict) and value.get("schemaVersion") == 1 else UNREADABLE


def use_system_time_zone():
    """Day keys follow the Mac's time zone like Nova's, not a TZ the agent's shell exported."""
    if "TZ" in os.environ:
        del os.environ["TZ"]
    time.tzset()


def cost_value(value):
    return value if isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value) and 0 <= value <= 100000 else None


def token_value(value):
    return value if isinstance(value, int) and not isinstance(value, bool) and 0 <= value <= 10000000000 else None


def sanitized_sessions(value, now):
    """Session baselines seen in the last SESSION_BASELINE_DAYS, newest SESSION_BASELINE_MAX kept."""
    if not isinstance(value, dict):
        return {}
    kept = {}
    for key, entry in value.items():
        if not isinstance(key, str) or not re.fullmatch(r"[a-f0-9]{64}", key) or not isinstance(entry, dict):
            continue
        seen = timestamp(entry.get("at"))
        if seen is None or seen < now - SESSION_BASELINE_DAYS * 86400 or seen > now + 60:
            continue
        clean = {"at": seen}
        if cost_value(entry.get("c")) is not None:
            clean["c"] = entry["c"]
        if token_value(entry.get("t")) is not None:
            clean["t"] = entry["t"]
        kept[key] = clean
    newest = sorted(kept, key=lambda name: kept[name]["at"])[-SESSION_BASELINE_MAX:]
    return {name: kept[name] for name in newest}


def baseline_growth(sessions, session, reported_cost, reported_tokens, fallback, now):
    """(cost growth, token growth, changed) for a status-line reading against the session's baseline. A session
    without a baseline takes `fallback` (its live record's last values) or else this reading, adding nothing;
    a reading below the baseline (a reset) re-baselines without growth."""
    entry = dict(sessions.get(session) or fallback or {})
    known = dict(entry)
    cost_delta, token_delta = 0.0, 0
    for field, value in (("c", reported_cost), ("t", reported_tokens)):
        if value is None:
            continue
        before = entry.get(field)
        if before is not None and value > before:
            if field == "c":
                cost_delta = value - before
            else:
                token_delta = value - before
        entry[field] = value
    changed = session not in sessions or any(entry.get(f) != known.get(f) for f in ("c", "t")) \
        or now - (timestamp(entry.get("at")) or 0) > 3600
    if changed:
        entry["at"] = now
        sessions[session] = entry
    return cost_delta, token_delta, changed


def update_activity(activity, provider, now, turn=False, step=False, failure=False, cost=0.0, tokens=0, active=True):
    """Adds one event to the local day's counts; an active minute counts once per tool."""
    days = activity.get("days") if isinstance(activity.get("days"), dict) else {}
    marks = activity.get("marks") if isinstance(activity.get("marks"), dict) else {}
    key = time.strftime("%Y-%m-%d", time.localtime(now))
    day = days.get(key) if isinstance(days.get(key), dict) else {}
    entry = day.get(provider) if isinstance(day.get(provider), dict) else {}
    totals = {name: counter(entry.get(name)) for name in ("turns", "steps", "minutes", "failures")}
    minute = int(now // 60)
    if active and marks.get(provider) != minute:
        totals["minutes"] = min(1440, totals["minutes"] + 1)
        marks[provider] = minute
    totals["turns"] += 1 if turn else 0
    totals["steps"] += 1 if step else 0
    totals["failures"] += 1 if failure else 0
    previous_cost = entry.get("costUSD")
    previous_cost = previous_cost if isinstance(previous_cost, (int, float)) and not isinstance(previous_cost, bool) and math.isfinite(previous_cost) and previous_cost >= 0 else None
    if cost > 0 or previous_cost is not None:
        totals["costUSD"] = round(min(100000.0, (previous_cost or 0) + max(0.0, cost)), 4)
    previous_tokens = entry.get("tokens")
    if tokens > 0 or (isinstance(previous_tokens, int) and not isinstance(previous_tokens, bool)):
        totals["tokens"] = min(10000000000, counter(previous_tokens, 10000000000) + max(0, tokens))
    day[provider] = totals
    days[key] = day
    for old in sorted(name for name in days if isinstance(name, str))[:-ACTIVITY_DAYS]:
        del days[old]
    result = {"schemaVersion": 1, "days": days, "marks": {name: value for name, value in marks.items() if name in EVENTS and isinstance(value, int)}}
    sessions = activity.get("sessions")
    if isinstance(sessions, dict) and sessions:
        result["sessions"] = sessions
    return result


def write_private(directory, filename, encoded):
    temporary = "." + secrets.token_hex(16) + ".tmp"
    try:
        output = os.open(temporary, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600, dir_fd=directory)
        try:
            with os.fdopen(output, "wb", closefd=False) as target:
                target.write(encoded)
                target.flush()
                os.fsync(output)
        finally:
            os.close(output)
        os.replace(temporary, filename, src_dir_fd=directory, dst_dir_fd=directory)
        temporary = None
    finally:
        if temporary:
            try:
                os.unlink(temporary, dir_fd=directory)
            except OSError:
                pass


def is_ended(directory, name):
    try:
        record = read_record(directory, name)
    except (OSError, ValueError, json.JSONDecodeError):
        return False
    return isinstance(record, dict) and record.get("state") == "ended"


def open_directory(path):
    """Traverse each component without following a symlink; caller selects fixed path."""
    absolute = os.path.abspath(path)
    fd = os.open("/", os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        for component in absolute.split("/")[1:]:
            try:
                next_fd = os.open(component, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=fd)
            except FileNotFoundError:
                os.mkdir(component, 0o700, dir_fd=fd)
                next_fd = os.open(component, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=fd)
            os.close(fd)
            fd = next_fd
        info = os.fstat(fd)
        if info.st_uid != os.getuid():
            raise ValueError("owner")
        os.fchmod(fd, 0o700)
        return fd
    except BaseException:
        os.close(fd)
        raise


def read_record(directory, filename):
    fd = os.open(filename, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=directory)
    try:
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_nlink != 1 or info.st_size > MAX_INPUT or info.st_mode & 0o077:
            raise ValueError("file")
        with os.fdopen(fd, "rb", closefd=False) as source:
            return json.loads(source.read(MAX_INPUT + 1))
    finally:
        os.close(fd)


def percent(value):
    return value if isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value) and 0 <= value <= 100 else None


def timestamp(value):
    return value if isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value) and value > 0 else None


def usage_from(payload, now):
    context = payload.get("context_window")
    limits = payload.get("rate_limits")
    context = context if isinstance(context, dict) else {}
    limits = limits if isinstance(limits, dict) else {}
    five = limits.get("five_hour")
    seven = limits.get("seven_day")
    five = five if isinstance(five, dict) else {}
    seven = seven if isinstance(seven, dict) else {}
    values = {"contextUsedPercent": percent(context.get("used_percentage")), "fiveHourUsedPercent": percent(five.get("used_percentage")), "sevenDayUsedPercent": percent(seven.get("used_percentage")), "fiveHourResetsAt": timestamp(five.get("resets_at")), "sevenDayResetsAt": timestamp(seven.get("resets_at")), "updatedAt": now}
    return values if any(values[key] is not None for key in ("contextUsedPercent", "fiveHourUsedPercent", "sevenDayUsedPercent")) else None


# Harness-injected context (system reminders, IDE selections, pasted content, slash-command echoes)
# arrives as XML-like blocks; none of it is the user's own words.
TAG_BLOCK = re.compile(r"^[ \t]*<([A-Za-z][\w:.-]*)\b[^>]*>.*?</\1\s*>", re.M | re.S)
TAG_LINE = re.compile(r"^</?[A-Za-z][\w:.-]*(?:[\s/>]|$)")
TAG_INLINE = re.compile(r"</?[A-Za-z][\w:.-]*(?:\s[^<>]*)?/?>")


def prompt_title(prompt):
    if not isinstance(prompt, str):
        return None
    fence = None
    inside_tag = False
    for line in TAG_BLOCK.sub("", prompt).splitlines():
        stripped = line.strip()
        if inside_tag:
            # A multi-line opening tag without a closing block: skip up to its ">".
            inside_tag = ">" not in stripped
            continue
        if fence:
            if stripped.startswith(fence):
                fence = None
            continue
        if stripped.startswith("```") or stripped.startswith("~~~"):
            fence = stripped[:3]
            continue
        if not stripped or stripped.startswith("/"):
            continue
        if TAG_LINE.match(stripped):
            inside_tag = ">" not in stripped
            continue
        text = TAG_INLINE.sub(" ", stripped)
        text = " ".join("".join(c for c in text if c.isprintable()).split())
        if text and not text.startswith("<"):
            return text[:60]
    return None


def usable_title(value):
    """Titles stored by older observers may hold a harness tag; they are dropped so the next prompt names the session."""
    if not isinstance(value, str) or not 0 < len(value) <= 80 or value.startswith("<") or re.search(r"</?[A-Za-z]", value):
        return None
    return value


def sanitized_previous_usage(value, now):
    if not isinstance(value, dict):
        return None
    updated = timestamp(value.get("updatedAt"))
    if updated is None or updated > now + 60:
        return None
    usage = {"contextUsedPercent": percent(value.get("contextUsedPercent")), "fiveHourUsedPercent": percent(value.get("fiveHourUsedPercent")), "sevenDayUsedPercent": percent(value.get("sevenDayUsedPercent")), "fiveHourResetsAt": timestamp(value.get("fiveHourResetsAt")), "sevenDayResetsAt": timestamp(value.get("sevenDayResetsAt")), "updatedAt": updated}
    # A carried-forward window whose reset passed is unknown, never 0 % used; it keeps its original read time.
    for window in ("fiveHour", "sevenDay"):
        resets = usage[window + "ResetsAt"]
        if resets is not None and resets <= now:
            usage[window + "UsedPercent"] = None
            usage[window + "ResetsAt"] = None
    return usage


def canonical_event(provider, payload, native=None):
    """The shared event name; Antigravity names its event on the command line, Cursor in the payload."""
    if provider in {"claude", "codex"}:
        return payload.get("hook_event_name")
    name = native or payload.get("hook_event_name")
    if not isinstance(name, str):
        return None
    if provider == "cursor":
        if name == "stop":
            status = payload.get("status")
            return "StopFailure" if status == "error" else "Interrupt" if status == "aborted" else "Stop"
        return CURSOR_EVENTS.get(name)
    if name not in ANTIGRAVITY_EVENTS:
        return None
    error = payload.get("error")
    failed = isinstance(error, str) and error.strip() != ""
    if name == "PostToolUse":
        return "PostToolUseFailure" if failed else "PostToolUse"
    if name == "Stop":
        return "StopFailure" if failed else "AgentResponse" if payload.get("fullyIdle") is False else "Stop"
    return name


def original_session(provider, payload):
    key = {"cursor": ("conversation_id", "session_id"), "antigravity": ("conversationId",)}.get(provider, ("session_id",))
    for name in key:
        value = payload.get(name)
        if isinstance(value, str) and 1 <= len(value) <= 256:
            return value
    return None


def project_folder(provider, payload):
    """The workspace folder's own name; never the path."""
    candidates = [payload.get("cwd")]
    roots = payload.get("workspace_roots") if provider == "cursor" else payload.get("workspacePaths") if provider == "antigravity" else None
    if isinstance(roots, list) and roots:
        candidates.insert(0, roots[0])
    for value in candidates:
        if isinstance(value, str):
            project = os.path.basename(value.rstrip("/"))
            project = "".join(c for c in project if c.isalnum() or c in " _-.")[:60]
            if project:
                return project
    return None


def base_name(value):
    if not isinstance(value, str):
        return None
    name = os.path.basename(value.strip().rstrip("/").replace("\\", "/"))
    name = "".join(c for c in name if c.isprintable() and c not in "<>")[:40].strip()
    return name or None


def command_word(value):
    """The command's first word (its program's base name), skipping leading VAR=value assignments."""
    if isinstance(value, list):
        value = value[0] if value and isinstance(value[0], str) else None
    if not isinstance(value, str):
        return None
    for token in value[:4096].split():
        if ENV_ASSIGNMENT.match(token):
            continue
        word = token.rsplit("/", 1)[-1]
        return word if COMMAND_WORD.fullmatch(word) else None
    return None


def tool_details(provider, native, payload):
    """(kind, name, ref source, duration seconds) for a tool event; only the kind, a base name and a command word leave here."""
    duration = None
    if provider == "antigravity":
        call = payload.get("toolCall")
        call = call if isinstance(call, dict) else {}
        tool_name, arguments = call.get("name"), call.get("args")
        if isinstance(arguments, str) and len(arguments) <= MAX_INPUT:
            try:
                arguments = json.loads(arguments)
            except ValueError:
                arguments = None
        step = payload.get("stepIdx")
        ref = "step:%d" % step if isinstance(step, int) and not isinstance(step, bool) else None
    else:
        tool_name, arguments = payload.get("tool_name"), payload.get("tool_input")
        ref = payload.get("tool_use_id")
        ref = "tool:" + ref if isinstance(ref, str) and 0 < len(ref) <= 256 else None
        raw = payload.get("duration") if provider == "cursor" else payload.get("duration_ms")
        if isinstance(raw, (int, float)) and not isinstance(raw, bool) and math.isfinite(raw) and 0 <= raw <= 86400000:
            duration = raw / 1000
    arguments = arguments if isinstance(arguments, dict) else {}
    if provider == "cursor" and native in {"beforeShellExecution", "afterShellExecution"}:
        return "run", command_word(payload.get("command")), None, duration
    if provider == "cursor" and native == "afterFileEdit":
        return "edit", base_name(payload.get("file_path")), None, None
    if not isinstance(tool_name, str):
        return None
    kind = TOOL_KINDS.get(tool_name)
    if kind is None:
        kind = "mcp" if tool_name.startswith(("mcp__", "mcp_", "MCP:")) else "tool"
    name = None
    if kind == "run":
        name = next((command_word(arguments.get(key)) for key in COMMAND_KEYS if arguments.get(key) is not None), None)
    elif kind in {"edit", "read"}:
        name = next((base_name(arguments.get(key)) for key in PATH_KEYS if isinstance(arguments.get(key), str)), None)
        if name is None and tool_name == "apply_patch":
            patch = next((arguments.get(key) for key in ("input", "patch", "command") if isinstance(arguments.get(key), str)), None)
            match = PATCH_FILE.search(patch[:MAX_INPUT]) if patch else None
            name = base_name(match.group(1)) if match else None
    return kind, name, ref, duration


def sanitized_steps(value, now):
    if not isinstance(value, list):
        return []
    steps = []
    for item in value[-MAX_STEPS:]:
        if not isinstance(item, dict) or item.get("kind") not in set(TOOL_KINDS.values()) | {"mcp", "tool"}:
            continue
        started = timestamp(item.get("startedAt"))
        if started is None or started > now + 60:
            continue
        step = {"kind": item["kind"], "startedAt": started}
        name = item.get("name")
        if isinstance(name, str) and base_name(name) == name:
            step["name"] = name
        duration = item.get("duration")
        if isinstance(duration, (int, float)) and not isinstance(duration, bool) and math.isfinite(duration) and 0 <= duration <= 86400:
            step["duration"] = duration
        if item.get("failed") is True:
            step["failed"] = True
        ref = item.get("ref")
        if isinstance(ref, str) and re.fullmatch(r"[a-f0-9]{16}", ref):
            step["ref"] = ref
        steps.append(step)
    return steps


# A step's end events arriving this close together (Cursor's postToolUse and afterFileEdit) are one step.
MERGE_WINDOW = 3


def counts_step(steps, event, details, ref, now):
    """Whether this event begins a step not seen before (a start, or an end without a recorded start)."""
    if details is None or event not in {"PreToolUse", "PostToolUse", "PostToolUseFailure"}:
        return False
    if ref and any(step.get("ref") == ref for step in steps):
        return False
    if event == "PreToolUse":
        return True
    kind, name = details[0], details[1]
    if any("duration" not in step and not step.get("failed") and step["kind"] == kind and step.get("name") == name for step in steps):
        return False
    if steps:
        last = steps[-1]
        finished = last["startedAt"] + last.get("duration", 0)
        if "duration" in last and last["kind"] == kind and last.get("name") in {None, name} and now - finished <= MERGE_WINDOW:
            return False
    return True


def update_steps(steps, event, details, ref, now):
    """Start a step on PreToolUse, finish it on PostToolUse(Failure); keep the last MAX_STEPS."""
    if details is None or event not in {"PreToolUse", "PostToolUse", "PostToolUseFailure"}:
        return steps
    kind, name, _, duration = details
    if event == "PreToolUse":
        if ref and any(step.get("ref") == ref for step in steps):
            return steps
        step = {"kind": kind, "startedAt": now}
        if name:
            step["name"] = name
        if ref:
            step["ref"] = ref
        return (steps + [step])[-MAX_STEPS:]
    failed = event == "PostToolUseFailure"
    match = None
    if ref:
        match = next((step for step in reversed(steps) if step.get("ref") == ref), None)
    if match is None:
        match = next((step for step in reversed(steps) if "duration" not in step and not step.get("failed")
                      and step["kind"] == kind and step.get("name") == name), None)
    if match is None and steps:
        last = steps[-1]
        finished = last["startedAt"] + last.get("duration", 0)
        if "duration" in last and last["kind"] == kind and last.get("name") in {None, name} and now - finished <= MERGE_WINDOW:
            if name:
                last["name"] = name
            if failed:
                last["failed"] = True
            return steps
    if match is None:
        match = {"kind": kind, "startedAt": now - duration if duration is not None else now}
        if name:
            match["name"] = name
        if ref:
            match["ref"] = ref
        steps = (steps + [match])[-MAX_STEPS:]
    if name and "name" not in match:
        match["name"] = name
    if duration is None:
        duration = max(0.0, now - match["startedAt"])
    match["duration"] = round(min(duration, 86400), 3)
    if failed:
        match["failed"] = True
    return steps


def observer(provider, payload, directory_path, statusline=False, include_project=False, native_event=None, environment=None):
    """directory_path injection exists for tests; CLI always uses account Application Support."""
    if provider not in EVENTS or not isinstance(payload, dict):
        return
    native = native_event or payload.get("hook_event_name")
    event = "StatusLine" if statusline and provider == "claude" else canonical_event(provider, payload, native_event)
    original_id = original_session(provider, payload)
    if event not in EVENTS[provider] or not isinstance(original_id, str) or not 1 <= len(original_id) <= 256:
        return
    if event == "Notification" and payload.get("notification_type") not in NOTIFICATION_TYPES:
        return
    session = hashlib.sha256((provider + ":" + original_id).encode("utf-8")).hexdigest()
    filename = provider + "-" + session + ".json"
    directory = open_directory(directory_path)
    lock = -1
    try:
        try:
            lock = os.open(".lock", os.O_WRONLY | os.O_CREAT | os.O_NOFOLLOW | os.O_NONBLOCK, 0o600, dir_fd=directory)
        except FileNotFoundError:
            # Hooks racing to create the lock file can see ENOENT once; the file exists by now.
            lock = os.open(".lock", os.O_WRONLY | os.O_CREAT | os.O_NOFOLLOW | os.O_NONBLOCK, 0o600, dir_fd=directory)
        info = os.fstat(lock)
        if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_nlink != 1 or info.st_mode & 0o077:
            return
        # Concurrent hooks (parallel tools, several sessions) wait briefly instead of dropping the event.
        for attempt in range(30):
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                break
            except BlockingIOError:
                if attempt == 29:
                    return
                time.sleep(0.03)
        # Read the clock only while holding the lock, so hooks that queued for it stay in order.
        now = time.time()
        previous = {}
        try:
            previous = read_record(directory, filename)
            if not isinstance(previous, dict) or previous.get("sessionID") != session or previous.get("provider") != provider or previous.get("schemaVersion") != 1:
                previous = {}
            if timestamp(previous.get("updatedAt")) is None or previous["updatedAt"] > now + 60:
                previous = {}
            elif previous["updatedAt"] > now:
                # A clock read a moment behind the last writer's (another core): keep the event, in order.
                if previous["updatedAt"] - now >= 5:
                    return
                now = previous["updatedAt"]
        except (OSError, ValueError, KeyError, json.JSONDecodeError):
            pass
        count = 0
        sweep = event in SWEEP_EVENTS
        with os.scandir(directory) as entries:
            for index, entry in enumerate(entries):
                if index >= MAX_SCAN:
                    break
                if TEMPORARY_NAME.fullmatch(entry.name):
                    info = entry.stat(follow_symlinks=False)
                    if stat.S_ISREG(info.st_mode) and info.st_uid == os.getuid() and info.st_mtime < now - TEMPORARY_RETENTION:
                        os.unlink(entry.name, dir_fd=directory)
                elif entry.name.endswith(".json"):
                    info = entry.stat(follow_symlinks=False)
                    owned = RECORD_NAME.fullmatch(entry.name) and stat.S_ISREG(info.st_mode) and info.st_uid == os.getuid()
                    expired = owned and info.st_mtime < now - 86400
                    ended = owned and sweep and entry.name != filename and info.st_mtime < now - ENDED_RETENTION and is_ended(directory, entry.name)
                    if expired or ended:
                        os.unlink(entry.name, dir_fd=directory)
                    else:
                        count += 1
        # A known session is always written; only a new one waits while the folder is full.
        if count >= MAX_RECORDS and not previous:
            return
        label = LABELS[provider]
        if include_project:
            label = project_folder(provider, payload) or label
        # A status-line refresh or a payload without cwd keeps the project already known.
        previous_label = previous.get("label")
        if label in set(LABELS.values()) and isinstance(previous_label, str) and 0 < len(previous_label) <= 80:
            label = previous_label
        # Conversation title: the first plain line of the session's first usable prompt, only with the opt-in flag.
        title = usable_title(previous.get("title"))
        if include_project and title is None and event == "UserPromptSubmit":
            title = prompt_title(payload.get("prompt"))
        cost = cost_value(previous.get("costUSD"))
        reported_cost = None
        if event == "StatusLine":
            reported = payload.get("cost")
            reported_cost = cost_value(reported.get("total_cost_usd") if isinstance(reported, dict) else None)
            if reported_cost is not None:
                cost = reported_cost
        state = previous.get("state", "unknown") if event == "StatusLine" else STATES.get(event, "unknown")
        # A response may land after the turn's Stop; it never reopens a finished turn.
        if event == "AgentResponse" and previous.get("state") in {"completed", "failed", "ended"}:
            state = previous["state"]
        if event == "Stop" and payload.get("stop_hook_active") is True:
            state = "working"
        if event == "PostToolUseFailure" and payload.get("is_interrupt") is True:
            state = "idle"
        previous_state = previous.get("state")
        if provider == "claude" and event in {"PreToolUse", "PermissionRequest"} and payload.get("tool_name") in INPUT_TOOLS:
            state = "awaitingInput"
        if event == "Notification":
            kind = payload.get("notification_type")
            if kind == "elicitation_dialog":
                state = "awaitingInput"
            elif kind == "permission_prompt" and previous_state == "awaitingInput":
                # The question or plan dialog itself may also announce a permission prompt.
                state = "awaitingInput"
            elif kind == "idle_prompt":
                # Only a turn left busy (interrupted with Esc, no Stop) goes quiet; any other record stays as it is.
                if previous_state not in {"working", "awaitingInput"}:
                    return
                state = "idle"
        if state not in VALID_STATES:
            state = "unknown"
        activity = timestamp(previous.get("activityUpdatedAt")) if event == "StatusLine" else now
        if activity is None or activity > now + 60:
            activity = now
        details = tool_details(provider, native, payload) if event in {"PreToolUse", "PostToolUse", "PostToolUseFailure", "PermissionRequest", "PermissionDenied"} else None
        tool = TOOL_FIELD.get(details[0], "tool") if details else None
        usage = usage_from(payload, now) if event == "StatusLine" else sanitized_previous_usage(previous.get("usage"), now)
        # When the current turn began, so a finished turn can show how long it took. Cursor and Antigravity
        # have no prompt event here: their turn begins with the first busy event after a quiet state.
        if provider in {"claude", "codex"}:
            new_turn = event == "UserPromptSubmit"
        else:
            new_turn = state == "working" and previous_state not in {"working", "awaitingApproval", "awaitingInput"}
        started = now if new_turn else timestamp(previous.get("turnStartedAt"))
        if started is not None and started > now + 60:
            started = None
        # The turn's last steps: kind, base name or command word, timing. A new turn starts an empty list.
        steps = [] if new_turn else sanitized_steps(previous.get("steps"), now)
        new_step = False
        if details:
            ref = details[2]
            ref = hashlib.sha256((provider + ":" + original_id + ":" + ref).encode("utf-8")).hexdigest()[:16] if ref else None
            new_step = counts_step(steps, event, details, ref, now)
            steps = update_steps(steps, event, details, ref, now)
        known_model = previous.get("model")
        model = model_name(payload) or (known_model if isinstance(known_model, str) and MODEL_NAME.fullmatch(known_model) else None)
        environment = os.environ if environment is None else environment
        app = host_app(provider, environment)
        known_app = previous.get("app")
        if app is None and isinstance(known_app, str) and len(known_app) <= 100 and BUNDLE_ID.fullmatch(known_app):
            app = known_app
        reference = open_ref(provider, environment)
        known_reference = previous.get("openRef")
        if reference is None and provider == "claude" and isinstance(known_reference, str) and OPEN_REF.fullmatch(known_reference):
            reference = known_reference
        # Session token total from the status line (input + output); the daily count adds its growth.
        known_tokens = counter(previous.get("tokens"), 10000000000)
        reported_tokens = status_tokens(payload) if event == "StatusLine" else None
        tokens = max(known_tokens, reported_tokens or 0)
        record = {"schemaVersion": 1, "provider": provider, "sessionID": session, "label": label, "event": event, "state": state, "tool": tool, "updatedAt": now, "activityUpdatedAt": activity, "usage": usage}
        if title:
            record["title"] = title
        if cost is not None:
            record["costUSD"] = round(cost, 4)
        if started is not None:
            record["turnStartedAt"] = started
        if steps:
            record["steps"] = steps
        if model:
            record["model"] = model
        if app:
            record["app"] = app
        if tokens > 0:
            record["tokens"] = tokens
        if reference:
            record["openRef"] = reference
        encoded = json.dumps(record, ensure_ascii=True, allow_nan=False, separators=(",", ":")).encode("utf-8")
        if len(encoded) > MAX_INPUT:
            return
        write_private(directory, filename, encoded)
        # Daily counts. Only working events count an active minute. Cost and tokens add only the growth over the
        # session's baseline in activity.json, which outlives the session record so a resumed session is not added twice.
        active = event in ACTIVE_EVENTS
        turn = new_turn and state == "working"
        failure = event == "StopFailure"
        source = payload.get("source") if event == "SessionStart" else None
        if not (active or turn or new_step or failure or event == "StatusLine" or source in {"startup", "resume", "clear"}):
            return
        stored = load_activity(directory)
        if stored is UNREADABLE:
            return
        sessions = sanitized_sessions(stored.get("sessions"), now)
        fallback = {}
        if cost_value(previous.get("costUSD")) is not None:
            fallback["c"] = previous["costUSD"]
        if token_value(previous.get("tokens")):
            fallback["t"] = previous["tokens"]
        cost_delta, token_delta, changed = 0.0, 0, False
        if event == "StatusLine":
            cost_delta, token_delta, changed = baseline_growth(sessions, session, reported_cost, reported_tokens, fallback, now)
        elif source == "startup" and session not in sessions:
            # A new session starts from zero, so its first status line counts in full.
            sessions[session] = {"c": 0, "t": 0, "at": now}
            changed = True
        elif source in {"resume", "clear"}:
            # Keep a known baseline; otherwise the record's last values, or else the first reading, become it.
            entry = sessions.get(session) or (dict(fallback) if fallback else None)
            if entry is not None:
                entry["at"] = now
                sessions[session] = entry
                changed = True
        if not (active or turn or new_step or failure or cost_delta > 0 or token_delta > 0 or changed):
            return
        stored["sessions"] = sessions
        updated = update_activity(stored, provider, now, turn=turn, step=new_step, failure=failure,
                                  cost=cost_delta, tokens=token_delta, active=active)
        encoded_activity = json.dumps(updated, ensure_ascii=True, allow_nan=False, separators=(",", ":")).encode("utf-8")
        if len(encoded_activity) <= ACTIVITY_MAX:
            write_private(directory, ACTIVITY_FILE, encoded_activity)
    finally:
        if lock >= 0:
            os.close(lock)
        os.close(directory)


def parse_arguments(arguments):
    """(provider, flags, native event) or None. `--event NAME` names the event for tools whose input lacks it."""
    if not arguments or arguments[0] not in EVENTS:
        return None
    flags, native, index = set(), None, 1
    while index < len(arguments):
        argument = arguments[index]
        if argument in {"--statusline", "--project-label"}:
            flags.add(argument)
        elif argument == "--event" and index + 1 < len(arguments) and native is None \
                and (arguments[index + 1] in ANTIGRAVITY_EVENTS or arguments[index + 1] in CURSOR_EVENTS or arguments[index + 1] == "stop"):
            native = arguments[index + 1]
            index += 1
        else:
            return None
        index += 1
    return arguments[0], flags, native


def reply(provider, native):
    """What a hook prints. Claude and Codex: nothing. Cursor: an empty object (no follow-up, no fields).
    Antigravity requires a decision for PreToolUse and Stop; "allow" defers to its own policy and lets the
    agent stop, so Nova never approves, denies or continues anything."""
    if provider == "cursor":
        return "{}"
    if provider == "antigravity":
        return '{"decision":"allow"}' if native in {"PreToolUse", "Stop"} else "{}"
    return None


def main():
    parsed = parse_arguments(sys.argv[1:])
    if parsed is None:
        return
    provider, flags, native = parsed
    try:
        raw = sys.stdin.buffer.read(MAX_INPUT + 1)
        if len(raw) > MAX_INPUT:
            return
        payload = json.loads(raw)
        home = pwd.getpwuid(os.getuid()).pw_dir
        directory = os.path.join(home, "Library", "Application Support", "NovaMac", "AgentEvents")
        use_system_time_zone()
        observer(provider, payload, directory, "--statusline" in flags, "--project-label" in flags, native)
        if "--statusline" in flags and isinstance(payload, dict):
            print(statusline_text(payload))
    finally:
        # The reply never depends on the input, so a failed observation still answers the same.
        output = reply(provider, native)
        if output is not None:
            print(output)


def statusline_text(payload):
    """Claude shows this line under its prompt; only model and context share, no paths or prompts."""
    model = payload.get("model")
    name = model.get("display_name") if isinstance(model, dict) else None
    name = name if isinstance(name, str) and 0 < len(name) <= 40 else "Claude"
    context = payload.get("context_window")
    used = percent(context.get("used_percentage")) if isinstance(context, dict) else None
    return name if used is None else "%s · %d%%" % (name, round(used))


if __name__ == "__main__":
    try:
        main()
    except BaseException:
        pass
    # Hooks never use a permission-decision exit status. Claude/Codex hooks print nothing (the status line prints
    # one plain line); Cursor/Antigravity hooks print the neutral reply their documented schema expects.
    sys.exit(0)
