---
name: generate-session-bridge
description: Generate session bridge configuration for cross-session context continuity. Configures SESSION-HANDOFF.md lifecycle, auto-memory scope, and watchPaths. Produces drafts for human approval — never auto-apply.
---

## Input

You receive a project profile JSON with these fields:
- `project_id`, `project_type`, `categories[]`
- `stack` (language, framework, database, external_apis)
- `patterns[]`, `complexity`
- `existing_harness.session_bridge` (boolean)

## Output

1. Session bridge config section in `.claude/settings.json` (under `sessionBridge` key)
2. `SESSION-HANDOFF.md` template in project root
3. `watchPaths` entries in SessionStart hook (merged into existing hook config)

## Role Split: auto-memory vs cc-harness

These two systems serve distinct purposes and must not be confused:

| System | Scope | Purpose |
|--------|-------|---------|
| auto-memory | Current session | Real-time context optimization, in-session recall |
| cc-harness session bridge | Cross-session | Historical trends, task continuity, Learner data |

cc-harness session bridge handles: SESSION-HANDOFF.md lifecycle, metric collection, and PROGRESS.md sync.
auto-memory handles: within-session tool call optimization and context reuse.

## auto-memory Scope

**Always set `auto_memory_scope` to `"project"`** — never `"user"`.

Using `"user"` scope risks cross-project memory contamination (e.g., database schema from project A appearing in project B's context). The `"project"` scope isolates memories to the current working directory.

```json
{
  "sessionBridge": {
    "auto_memory_scope": "project",
    "session_handoff": true,
    "handoff_file": "SESSION-HANDOFF.md"
  }
}
```

## SESSION-HANDOFF.md Lifecycle

This file acts as the handoff document between Claude sessions.

**Written at session end** (Stop hook → session-end.sh):
- Current task description and status
- Modified files list (`git diff --name-only`)
- Active branch and last commit SHA
- Blockers or decisions pending
- Next recommended action

**Loaded at session start** (SessionStart(startup) hook → session-start.sh):
- Displayed as first context injection
- Parsed by /catchup command

### SESSION-HANDOFF.md Template

Generate this template for the project root. The Stop hook populates it automatically.

```markdown
# Session Handoff — {project_id}

**Last session:** {timestamp}
**Branch:** {git_branch}
**Last commit:** {git_sha}

## Current Task
{task_description}
Status: {in_progress|blocked|complete}

## Modified Files
{git_diff_name_only}

## Pending Decisions
{decisions_list_or_none}

## Next Action
{recommended_next_step}

## Metrics
Session cost: ${cost}
Tools used: {tool_count}
Permission denials: {denial_count}
```

## watchPaths Configuration

watchPaths tells the SessionStart hook which files to monitor for changes between sessions. When a watched file changes, the hook alerts Claude at session start.

**Always include these base paths:**
```json
["package.json", "pyproject.toml", ".env.example", "requirements.txt", "go.mod", "Cargo.toml"]
```

Add paths based on `stack` and `project_type`:

| Condition | Additional watchPaths |
|-----------|----------------------|
| `stack.database` present | `"alembic.ini"`, `"migrations/"`, `"schema.sql"` |
| `project_type == "web-frontend"` | `"tsconfig.json"`, `"vite.config.*"`, `"webpack.config.*"` |
| `project_type == "api-backend"` | `"openapi.yaml"`, `"openapi.json"`, `"Dockerfile"` |
| `project_type == "ml-service"` | `"configs/model.yaml"`, `"requirements-train.txt"` |
| `project_type == "automation-bot"` | `"crontab"`, `"scheduler.py"`, `"jobs/"` |
| `project_type =~ "data-pipeline"` | `"docker-compose.yml"`, `"kafka-config.yaml"`, `"airflow.cfg"` |

## /harness catchup Integration

The `/catchup` command uses session bridge data to restore context. Ensure the session bridge config includes:

```json
{
  "sessionBridge": {
    "catchup_sources": [
      "SESSION-HANDOFF.md",
      "PROGRESS.md",
      ".claude/metrics/session-history.jsonl"
    ]
  }
}
```

## Approval Protocol

1. Show the `sessionBridge` config block
2. Show the SESSION-HANDOFF.md template with placeholders
3. List watchPaths with rationale for each entry
4. Display: "Review session bridge config. Approve, modify paths, or reject."
5. Write only after explicit user approval
6. If `existing_harness.session_bridge` is true, read current config first — merge only, preserve user-modified sections
