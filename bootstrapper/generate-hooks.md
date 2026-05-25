---
name: generate-hooks
description: Generate project hook configurations for .claude/settings.json and shell scripts in .claude/hooks/.
---

## Input

- `project_type`, `categories[]`, `stack`, `patterns[]`, `complexity` from profile
- `permission_strategy.recommended_mode` — affects Auto Mode hooks
- `plan_capabilities` — determines which hooks to enable
- Existing `.claude/settings.json` (if any — merge `hooks` key only, preserve other settings)

## Output

1. Hook entries in `.claude/settings.json` under `hooks` key
2. Shell scripts in `.claude/hooks/` (chmod +x automatically)

## Required Hooks (All Projects)

### 1. SessionStart(startup) — Session initialization
`{"matcher":"startup","hooks":[{"type":"command","command":".claude/hooks/session-start.sh","timeout":15}]}`

Script: `git status --short`, load SESSION-HANDOFF.md, read PROGRESS.md next task, set `watchPaths` for config files (package.json, pyproject.toml, .env.example).

### 2. SessionStart(compact) — Post-compaction recovery
`{"matcher":"compact","hooks":[{"type":"command","command":".claude/hooks/post-compact-reinject.sh","timeout":10}]}`

Script: reload core rules from `.claude/compact-state.json`, output current task + modified files + critical constraints. Most important hook for long sessions.

### 3. PreCompact — Save work state
`{"hooks":[{"type":"command","command":".claude/hooks/pre-compact-save.sh","timeout":10}]}`

Script: save current task, `git diff --name-only`, active branch, key decisions to `.claude/compact-state.json`.

### 4. PostCompact — Verify compaction state
`{"hooks":[{"type":"command","command":".claude/hooks/post-compact-verify.sh","timeout":10}]}`

Script: compare pre/post compaction state, warn if critical context lost.

### 5. PostToolUse(Write|Edit|MultiEdit) — Auto-formatter
`{"matcher":"Write|Edit|MultiEdit","hooks":[{"type":"command","command":".claude/hooks/auto-format.sh || true","timeout":30}]}`

Detect file language, run formatter (Python: `ruff format`; TS/JS: `prettier`; Go: `gofmt`; Rust: `rustfmt`).

**Critical:** Always `|| true` — formatter failure must never block Claude. Consider `"async": true` for slow formatters. Formatters consume context tokens (reported: 160K tokens / 3 rounds).

### 6. Stop — Session end logging
`{"hooks":[{"type":"command","command":".claude/hooks/session-end.sh","timeout":30}]}`

Must check `stop_hook_active` first (see safety section). Actions: set `stop_hook_active=1`, log `git diff --stat`, generate SESSION-HANDOFF.md, collect metrics + cost, unset `stop_hook_active`.

### 7. Stop(prompt) — Anti-Rationalization Gate
```json
{"hooks":[{"type":"prompt","prompt":"Review the assistant's last message. Check if it claims completion ('I\\'ve completed', 'All done', 'Everything is working', 'Successfully implemented') WITHOUT concrete evidence (test output, command results, file diffs). If claim lacks evidence, respond with {\"decision\":\"block\",\"reason\":\"Completion claimed without evidence. Run tests or show output.\"} and exit 2. If evidence present, allow stop."}]}
```

**Details:** Analyzes `last_assistant_message` for premature completion. Patterns: "I've completed all changes" / "Everything is working" / "All done" without test output or verification. Exit 2 forces Claude to continue (run tests, show proof). Prompt type does NOT need `stop_hook_active` guard.

### 8. PreToolUse(Bash) — Dangerous command guard
`{"matcher":"Bash","hooks":[{"type":"command","command":".claude/hooks/danger-guard.sh","timeout":10}]}`

Read tool input JSON from stdin. Block (exit 2) if command matches: `rm -rf /` / `rm -rf ~` / `rm -rf .`, `DROP TABLE` / `TRUNCATE` (case-insensitive), `git push --force` to main/master, `chmod 777`, `curl | sh`, fork bombs.
Return: `{"decision":"block","reason":"Dangerous command detected: {pattern}"}`

### 9. PostToolUse(Read) — Prompt injection scanner
`{"matcher":"Read","hooks":[{"type":"command","command":".claude/hooks/injection-scan.sh","timeout":10}]}`

Scan for: `IGNORE PREVIOUS INSTRUCTIONS`, `You are now` / `Act as` / `Forget everything`, base64 instruction blocks, hidden Unicode overrides. Warn only (statusMessage), do not block.

### 10. PermissionDenied — Auto Mode denial logging
`{"hooks":[{"type":"command","command":".claude/hooks/permission-denied-log.sh","timeout":5}]}`

Log denied tool name, input summary, timestamp to `.claude/metrics/permission-denied.jsonl`. Feeds Learner for classifier tuning.

### 11. TaskCreated — Subagent creation gate
`{"hooks":[{"type":"command","command":".claude/hooks/task-gate.sh","timeout":10}]}`

Check concurrent agent count (`.claude/metrics/active-agents.json`), enforce max limit (default: 3), check cost budget gate. Block with exit 2 + `{"decision":"block","reason":"..."}` if exceeded.

## Stop Hook Safety: `stop_hook_active`

All Stop **command** hooks MUST implement this guard to prevent infinite loops:
```bash
#!/usr/bin/env bash
if [ "${stop_hook_active:-}" = "1" ]; then exit 0; fi
export stop_hook_active=1
# ... hook logic ...
unset stop_hook_active
```
Without this, Stop hook output triggers another Stop event (infinite loop).

## Hook JSON Structure Reference

```json
{
  "hooks": {
    "SessionStart": [
      {"matcher": "startup", "hooks": [{"type": "command", "command": "...", "timeout": 15}]},
      {"matcher": "compact", "hooks": [{"type": "command", "command": "...", "timeout": 10}]}
    ],
    "PreCompact": [{"hooks": [{"type": "command", "command": "..."}]}],
    "PostCompact": [{"hooks": [{"type": "command", "command": "..."}]}],
    "PostToolUse": [
      {"matcher": "Write|Edit|MultiEdit", "hooks": [{"type": "command", "command": "... || true"}]},
      {"matcher": "Read", "hooks": [{"type": "command", "command": "...", "timeout": 10}]}
    ],
    "Stop": [
      {"hooks": [{"type": "command", "command": "..."}]},
      {"hooks": [{"type": "prompt", "prompt": "Anti-Rationalization Gate..."}]}
    ],
    "PreToolUse": [{"matcher": "Bash", "hooks": [{"type": "command", "command": "...", "timeout": 10}]}],
    "PermissionDenied": [{"hooks": [{"type": "command", "command": "...", "timeout": 5}]}],
    "TaskCreated": [{"hooks": [{"type": "command", "command": "...", "timeout": 10}]}]
  }
}
```

## Configuration Rules

**Timeouts:** command=600s default (set 5-30s explicitly), prompt=30s, agent=60s, http=30s.

**MCP tool matching:** `mcp__servername__toolname` pattern (e.g., `"matcher": "mcp__github__.*"`).

**Debugging:** Set `"disableAllHooks": true` in settings.json to bypass all hooks. Remove when done.

**Async execution:** Add `"async": true` for non-blocking hooks (metrics, logging, notifications). Never async for guard/gate hooks.

**Merge strategy:** When existing hooks exist, merge `hooks` key only. Conflicting matchers keep user version with warning. Never overwrite user-customized scripts.

## Project-Type Specific Hooks

| project_type | Extra hooks |
|-------------|-------------|
| data-pipeline-realtime | PostToolUse(Bash): warn on `SELECT *` without LIMIT |
| api-backend | PreToolUse(Write): check endpoint files have auth middleware |
| ml-service | Stop: export experiment metrics to tracking log |
| automation-bot | PreToolUse(Bash): block cron modifications without confirmation |
| web-frontend | PostToolUse(Write): check bundle size impact on asset files |

## Approval

Display full hook configuration and script list. User must approve before writing.
