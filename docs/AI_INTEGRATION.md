# AI agents integration

Nova's **AI agents** module shows live status for coding agent sessions in the notch, in a desktop widget and in peek alerts: working, waiting for you, done or failed, with the last few steps and plan usage where the tool reports it.

Supported tools: **Claude Code**, **Codex**, **Cursor** and **Antigravity**.

The integration is **observe-only**. Nova never approves, denies, blocks, continues or starts anything. When an agent waits for approval, Nova shows it and can bring the agent's app to the front; the decision stays with you.

## How it works

```
agent ──(official hook)──▶ nova_agent_hook.py ──▶ ~/Library/Application Support/NovaMac/AgentEvents/*.json ──▶ Nova
```

1. Each tool runs `scripts/nova_agent_hook.py` through its own documented hook mechanism. Claude Code also feeds it through its status line.
2. The script reads the hook's JSON input from stdin, keeps a small sanitised summary, and writes one record per session.
3. Nova watches that folder only while the AI module is on. There is no polling loop and no network traffic.

The script uses only the Python 3 standard library and always exits with status 0, so it can never change an agent's behaviour.

## Setup in Settings (recommended)

Requirements: Python 3, and a tool version that supports hooks.

1. Open **Settings › Connections › AI**.
2. Under **Setup**, choose a tool and click **Install & connect**, then confirm.
3. Start a **new** agent session. If the tool asks you to trust new hooks, approve them in the tool (Codex: `/hooks`).

What Install & connect does:

- Creates a stable folder at `~/Library/Application Support/NovaMac/AgentSetup/NovaAgentSetup-<id>/` with the script, the hook fragments and a short guide.
- Merges Nova's hooks into the tool's own configuration file:

  | Tool | File |
  | --- | --- |
  | Claude Code | `~/.claude/settings.json` |
  | Codex | `~/.codex/hooks.json` |
  | Cursor | `~/.cursor/hooks.json` |
  | Antigravity | `~/.gemini/config/hooks.json` (entry `nova-agent-observer`) |

- Keeps every existing setting and hook; only earlier Nova entries are replaced.
- Saves the previous file once as `<file>.nova-backup-<UUID>`, keeping only the latest backup.
- Refuses to touch the file if it is a symlink or hard link, sits in an unsafe directory, is too large or isn't valid JSON, or changes during the merge.
- **Claude Code:** adds Nova's status line only if you have none, or to replace an earlier Nova line. Your own status line is never replaced.
- **Codex:** if `~/.codex/config.toml` turns hooks off (`[features] hooks = false`), Nova reports it and doesn't edit that file.

"Installed" means the configuration is in place. The connection shows as live once a real session sends its first event.

## Manual setup

Use **Manual setup** in the same section to export the files without changing any configuration. Then:

1. Keep the exported folder where it is. Hook commands use its absolute path (`python3 -I '<folder>/nova_agent_hook.py' …`).
2. Merge the fragment for your tool into its configuration file (see the table above). Append to existing event arrays; don't replace the file.
   - `claude-hooks.fragment.json`: events under `hooks`.
   - `codex-hooks.fragment.json`: events under `hooks`, in `~/.codex/hooks.json` or a trusted project's `.codex/hooks.json`.
   - `cursor-hooks.fragment.json`: events under `hooks` (`version: 1`).
   - `antigravity-hooks.fragment.json`: the single `nova-agent-observer` entry.
3. **Claude plan usage (optional):** `claude-statusline.fragment.json` sets Nova as the status line. It prints one short line (model and context use). If you already have a status line, keep it and pass the same stdin JSON to `nova_agent_hook.py claude --statusline` from your script instead.
4. Turn on the AI module in Nova and start a new session.

To remove the integration, delete the commands that point to `nova_agent_hook.py` from the tool's configuration.

Official references: [Claude Code hooks](https://code.claude.com/docs/en/hooks) · [Claude Code status line](https://code.claude.com/docs/en/statusline) · [Codex hooks](https://learn.chatgpt.com/docs/hooks) · [Cursor hooks](https://cursor.com/docs/agent/hooks) · [Antigravity hooks](https://antigravity.google/docs/hooks)

## States

| State | Set by | Shown as |
| --- | --- | --- |
| **Ready** (`idle`) | Session start, interrupt, an interrupted turn going idle | Waiting for your next message |
| **Working** | Prompt submitted, tool start/finish, tool failure, permission denied, agent response | Busy, with the latest steps. After 5 minutes without events it reads as *quiet* (a long build or command) but stays working. |
| **Needs approval** (`awaitingApproval`) | Permission request, Claude permission notification | Waiting for you; a peek alert can announce it |
| **Needs input** (`awaitingInput`) | Claude question or plan dialog | Waiting for your answer |
| **Done** (`completed`) | `Stop` | The turn ended, with its duration. Becomes Ready after 10 minutes. |
| **Failed** | Claude `StopFailure` | The turn ended with an error. Becomes Ready after 10 minutes. |
| **Ended** | `SessionEnd` | Hidden at once |
| **Unknown** | Unrecognised event or invalid timestamp | No assumption is made |

Notes:

- A waiting state never expires on its own: an unanswered approval stays visible.
- A single tool failure doesn't fail the session.
- *Done* means the agent finished its turn, not that the task succeeded.
- Sessions without activity for 30 minutes leave the list.
- Cursor and Antigravity have no prompt event, so a turn starts with the first busy event after a quiet state.

### Plan usage

- **Claude Code:** context window use and the 5-hour / 7-day plan windows come from the status line. Missing values stay missing (never shown as 0 %). Readings older than 5 minutes are hidden, and windows whose reset time has passed are dropped.
- **Codex:** plan limits come from the documented `codex app-server` (`account/rateLimits/read`). A short-lived process runs only while an AI surface is visible, at most every 5 minutes. Account identifiers aren't kept.
- **Cursor and Antigravity:** activity only, no usage.

## Local record contract

**Location:** `~/Library/Application Support/NovaMac/AgentEvents/`, resolved from the account's home directory (not `$HOME`).

**File name:** `<provider>-<sha256>.json`, where the hash is of the provider and the tool's session ID. Raw session IDs are never stored.

**Schema 1 fields:**

| Field | Content |
| --- | --- |
| `schemaVersion`, `provider`, `sessionID` | `1`, `claude` / `codex` / `cursor` / `antigravity`, hashed ID |
| `label` | Tool name, or the project folder's base name (not its path) |
| `title` | First plain line of the session's first prompt, up to 60 characters |
| `state`, `event`, `tool` | State above, canonical event name, tool category (`shell`, `files`, `mcp`, `tool`) |
| `updatedAt`, `activityUpdatedAt`, `turnStartedAt` | Epoch seconds. Status line refreshes don't count as activity. |
| `steps` | The turn's last 5 steps: kind (run, edit, read, search, web, agent, mcp, tool), file base name or the command's first word, timing, failure flag |
| `usage` | Claude context and plan window percentages and reset times |
| `model`, `costUSD`, `tokens` | As reported by the tool's status line or hook input |
| `app` | Bundle identifier of the terminal or editor running the agent, so Nova can bring it to the front |
| `openRef` | Claude desktop conversation reference, for opening it directly |

`activity.json` next to the records keeps **daily aggregates** per tool: turns, steps, active minutes, failures, cost and tokens. Up to 400 days, and never any prompts, paths or titles.

`label` and `title` are written because the installed hooks pass `--project-label`. Remove that flag to keep only the tool name. Like any detail, they disappear on surfaces where **Hide details** is on.

## Privacy and safety

- **Never recorded:** full prompts, commands and their arguments, tool input or output, file contents, full paths, transcripts, error text, environment variables or API keys.
- **Input limits:** stdin and each record are capped at 64 KiB; larger payloads are ignored.
- **File safety:** the folder is `0700` and files are `0600`. Writes use a temporary file and an atomic rename. Symlinks are never followed, and reads check ownership, regular file type and a single hard link.
- **Retention:** at most 100 session records. Ended sessions are removed after 5 minutes, all other records after 24 hours. If the folder is full, new sessions wait while known ones keep updating.
- **Concurrency:** parallel hooks wait briefly on a lock. If an event is dropped, the next one corrects the state; an agent is never blocked.
- **Trust model:** any process running as your user can write to this folder. It is a local status channel, not authenticated telemetry.
- **Replies:** Claude Code and Codex hooks print nothing. Cursor gets `{}`. Antigravity gets `{"decision":"allow"}` where its schema requires a decision, which defers to Antigravity's own policy. Nova never grants permissions.
