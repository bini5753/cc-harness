---
name: generate-commands
description: Generate .claude/commands/*.md files from project profile. Each file becomes a slash command. Produces a draft for human approval — never auto-apply.
---

## Input

You receive a project profile JSON with these fields:
- `project_id`, `project_type`, `categories[]`
- `stack` (language, framework, database, scheduler, external_apis)
- `patterns[]`, `complexity`
- `existing_harness.commands` (count of existing command files)

## Output: .claude/commands/*.md Files

Each file becomes a `/filename` slash command in Claude Code.

### Common Commands (All Projects)

Always generate these 12 commands:

| Command | File | effort | Purpose |
|---------|------|--------|---------|
| /status | status.md | low | Git status + TODO list + recent changes summary |
| /review | review.md | medium | Code review on recent changes |
| /test | test.md | medium | Run tests + analyze results + suggest fixes on failure |
| /catchup | catchup.md | low | Restore session context from SESSION-HANDOFF.md |
| /compact-guide | compact-guide.md | low | Context usage % + optimal compaction timing advice |
| /plan | plan.md | medium | Enter planning mode for non-trivial tasks |
| /cost-check | cost-check.md | low | Current session cost summary + optimization tips |
| /auto-mode-check | auto-mode-check.md | low | Auto Mode classifier status + denial history |
| /schedule-check | schedule-check.md | low | Active /loop + Scheduled Tasks status |
| /plan-check | plan-check.md | low | Available plan features (Auto Mode, Code Review, Cloud Tasks) |
| /cloud-tasks | cloud-tasks.md | low | Cloud Scheduled Tasks status + recommendations |
| /ci-status | ci-status.md | low | claude-code-action workflow + Auto-Fix PR status |

### Type-Specific Commands

Add commands based on `project_type`. Max **10 total** per project — if the 12 common commands already hit the limit, move type-specific ones to skills instead.

| project_type | Extra command | File | Purpose |
|-------------|---------------|------|---------|
| data-pipeline / data-pipeline-realtime | /pipeline-status | pipeline-status.md | Collector health + queue depth + lag metrics |
| api-backend | /api-status | api-status.md | Endpoint health + recent error rates |
| web-frontend | /build | build.md | Run build + bundle size diff vs last commit |
| ml-service | /experiment | experiment.md | Active experiment runs + latest metrics |
| automation-bot | /bot-status | bot-status.md | Scheduler jobs + last run times + failure count |
| cli-tool | /release-check | release-check.md | Version bump check + changelog draft |
| fullstack | /deploy-check | deploy-check.md | Frontend build + backend health + DB migration status |
| content-agent | /content-status | content-status.md | Published/draft counts + scheduled content queue |

> If project_type is `hybrid`, include type-specific commands for each matched component type, up to the 10-command cap.

### Built-in Commands — Do NOT Duplicate

These are built into Claude Code and must NOT be recreated as custom commands:
- `/rewind` — session rollback
- `/copy` — copy last response
- `/schedule` — create scheduled task
- `/powerup` — install Claude Code extension

### Command File Format

```markdown
---
name: {command-name}
description: {one-line description shown in command picker}
effort: low|medium|high
---

{Prompt body — written in imperative, second person.}

{Reference $ARGUMENTS for user-provided arguments if needed.}
```

### Example: status.md

```markdown
---
name: status
description: Summarize current project state — git, todos, recent changes.
effort: low
---

Run `git status --short` and `git log --oneline -5`. List any TODO/FIXME comments
added in the last commit. Show which files changed most recently.
Output a 5-line summary: branch, last commit, changed files, open TODOs, next task
from PROGRESS.md if it exists.
```

### Example: pipeline-status.md (data-pipeline type)

```markdown
---
name: pipeline-status
description: Check data pipeline health — collector status, queue depth, lag.
effort: low
---

Check the health of all data collectors. Show:
1. Each collector's last successful run time
2. Queue depth (if applicable)
3. Any lag warnings or missed windows
4. Last 3 pipeline errors from logs

Summarize in a table. Flag anything requiring immediate attention.
```

## Generation Rules

1. **effort: low** for read-only status commands; **medium** for actions that run tests or builds; **high** for commands that make changes
2. Prompt body must be specific to the project's `stack` — reference actual test commands, build tools, file paths derived from the profile
3. If `existing_harness.commands > 0`, read existing files first — merge only, never overwrite user-customized content
4. Commands exceeding the 10-per-project cap go into skills (`.claude/skills/`) instead
5. Never put dangerous operations (rm, force-push) in command prompts

## Approval Protocol

1. List all commands to generate with one-line description each
2. Display to user: "Review the command list. Approve, edit, or reject individual commands."
3. Only write files after explicit user approval
