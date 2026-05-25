---
name: generate-schedule
description: Generate /loop presets, Desktop Scheduled Tasks, and Cloud Scheduled Tasks configuration from project profile. Minimum 5-minute loop interval enforced. Produces drafts for human approval — never auto-apply.
---

## Input

You receive a project profile JSON with these fields:
- `project_id`, `project_type`, `categories[]`
- `stack` (language, framework, database, scheduler)
- `patterns[]`, `complexity`
- `plan_capabilities.cloud_tasks` — boolean (Cloud Scheduled Tasks availability)
- `plan_capabilities.desktop_tasks` — boolean (Desktop Scheduled Tasks availability)
- `existing_harness.schedule_config` (boolean)

## Output

1. `/loop` presets for recurring in-session tasks
2. Desktop Scheduled Tasks configuration (local machine, recurring)
3. Cloud Scheduled Tasks configuration (remote agents, min 1-hour interval)

## /loop Presets

/loop runs a prompt or slash command on a recurring interval within a session.

**Hard constraint: minimum 5-minute interval.** Never generate a /loop with interval < 5m.

Each /loop iteration is an independent token consumption event. Use concise prompts and `haiku` model when possible.

### Type-Specific /loop Presets

Generate loop presets based on `project_type`:

| project_type | Preset name | Interval | Command/prompt |
|-------------|-------------|----------|----------------|
| `api-backend` | health-check | 10m | `/api-status` — check endpoint health and recent errors |
| `api-backend` | test-watch | 15m | Run test suite, report failures, suggest fixes |
| `data-pipeline*` | pipeline-watch | 5m | `/pipeline-status` — collector health, queue depth, lag |
| `data-pipeline*` | data-quality | 30m | Validate recent data samples against schema |
| `web-frontend` | build-watch | 15m | Run build, diff bundle size vs last commit, warn on size regression |
| `ml-service` | experiment-monitor | 30m | Check active training runs, log latest metrics, alert on divergence |
| `ml-service` | gpu-watch | 10m | Monitor GPU utilization, warn on >90% sustained allocation |
| `automation-bot` | job-health | 10m | `/bot-status` — job run times, failure count, stuck jobs |
| `automation-bot` | queue-depth | 5m | Monitor task queue depth, alert if growing unbounded |

Output as a `loopPresets` config block:
```json
{
  "scheduleConfig": {
    "loopPresets": [
      {
        "name": "{preset-name}",
        "interval": "{interval}",
        "command": "{/command or prompt text}",
        "model": "haiku|sonnet",
        "description": "{one line}"
      }
    ]
  }
}
```

Use `haiku` for status checks (read-only, low complexity). Use `sonnet` for presets that may require analysis or fixes.

## Desktop Scheduled Tasks

Desktop Scheduled Tasks run on the local machine on a recurring schedule (uses cron under the hood).

Generate desktop tasks for local development workflows:

| Condition | Task | Schedule |
|-----------|------|----------|
| `stack.database` present | DB backup reminder | Daily at 11pm |
| Any project | PROGRESS.md sync check | Daily at 9am |
| `project_type == "data-pipeline*"` | Stale data alert | Every 6 hours |
| `project_type == "automation-bot"` | Job failure digest | Daily at 8am |

```json
{
  "scheduleConfig": {
    "desktopTasks": [
      {
        "name": "{task-name}",
        "schedule": "cron: 0 23 * * *",
        "prompt": "{self-contained prompt}",
        "description": "{one line}"
      }
    ]
  }
}
```

Only generate if `plan_capabilities.desktop_tasks == true`. Otherwise skip this section.

## Cloud Scheduled Tasks

Cloud Scheduled Tasks run as remote agents on a schedule. Minimum interval: 1 hour.

**Critical requirement: each prompt must be fully self-contained.** Cloud tasks run without interactive context — they cannot ask follow-up questions. Every prompt must include all necessary context to complete the task independently.

Self-contained prompt checklist:
- What the task is and why
- Where to find relevant files (explicit paths)
- What success looks like
- What to do if it fails (specific fallback action)
- Output format (where to write results)

### Type-Specific Cloud Task Presets

| project_type | Task | Interval | Prompt focus |
|-------------|------|----------|-------------|
| `api-backend` | nightly-review | 24h | Review changes from last 24h, check security, write review to `.claude/reports/nightly-{date}.md` |
| `data-pipeline*` | daily-data-audit | 24h | Validate yesterday's data completeness, write anomalies to `.claude/reports/data-audit-{date}.md` |
| `ml-service` | experiment-summary | 24h | Summarize completed experiments, update `EXPERIMENTS.md` with metrics and conclusions |
| `web-frontend` | weekly-dependency-check | 168h | Check for outdated dependencies, create PR with updates for non-breaking upgrades |
| `automation-bot` | weekly-job-audit | 168h | Audit all scheduled jobs for drift from spec, flag mismatches in `.claude/reports/job-audit-{date}.md` |

Only generate if `plan_capabilities.cloud_tasks == true`. Otherwise output:
> "Cloud Scheduled Tasks not available on current plan. Using Desktop Scheduled Tasks as alternative."

```json
{
  "scheduleConfig": {
    "cloudTasks": [
      {
        "name": "{task-name}",
        "interval": "24h",
        "prompt": "{full self-contained prompt}",
        "description": "{one line}"
      }
    ]
  }
}
```

## Approval Protocol

1. List all /loop presets with interval and model
2. List desktop tasks (if available) with schedule
3. List cloud tasks (if available) with interval — highlight self-contained prompt requirement
4. Warn if any interval is under 5 minutes (loop) or 1 hour (cloud)
5. Display: "Review schedule config. Adjust intervals, enable/disable individual tasks, or modify prompts."
6. Write only after explicit user approval
7. If `existing_harness.schedule_config` is true, merge only — preserve user-modified presets
