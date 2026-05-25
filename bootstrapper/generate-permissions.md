---
name: generate-permissions
description: Generate .claude/settings.json permissions section and settings.local.json Auto Mode presets from project profile. Produces drafts for human approval — never auto-apply.
---

## Input

You receive a project profile JSON with these fields:
- `project_id`, `project_type`, `categories[]`
- `stack` (language, framework, database, external_apis)
- `permission_strategy.recommended_mode` — current stage in 5-stage progression
- `plan_capabilities.auto_mode` — whether plan supports Auto Mode (Team plan only)
- `existing_harness.settings_json` (boolean)

Reference `profiles/permission-presets.json` for type-specific presets.

## Output

1. `permissions` section in `.claude/settings.json`
2. `.claude/settings.local.json` (Auto Mode presets only — if plan supports it)

## Permission Mode Progression (5 Stages)

| Stage | Mode | When to use |
|-------|------|-------------|
| 1 | manual | Brand new project, no Learner data yet |
| 2 | plan | After first /plan session; Claude suggests, user approves each action |
| 3 | acceptEdits | Default start. Edit/Write operations need approval; Bash auto-runs known-safe |
| 4 | auto | After Learner data shows stable patterns (no frequent denials) |
| 5 | full-auto | High-trust projects only, all operations auto-approved |

**New projects always start at `acceptEdits` (stage 3).** Advance only after Learner metrics accumulate (minimum 10 sessions).

## settings.json: allow Rules

Always include these three in `allow`:
```json
["Read", "Glob", "Grep"]
```

Add Write/Edit based on project scope — include when the project's primary work is file modification:
```json
["Write", "Edit", "MultiEdit"]
```

Add Bash entries for known-safe commands only (derived from `stack`):

| stack.language | Safe Bash patterns to allow |
|---------------|-----------------------------|
| python | `Bash(python *)`, `Bash(pytest *)`, `Bash(pip *)`, `Bash(uv *)`, `Bash(ruff *)` |
| typescript/javascript | `Bash(npm *)`, `Bash(npx *)`, `Bash(node *)`, `Bash(tsc *)`, `Bash(eslint *)` |
| go | `Bash(go *)` |
| rust | `Bash(cargo *)` |
| all | `Bash(git status)`, `Bash(git diff *)`, `Bash(git log *)`, `Bash(git add *)`, `Bash(git commit *)` |

## settings.json: deny Rules (Always Include)

```json
[
  "Bash(rm -rf *)",
  "Bash(git push --force)",
  "Write(.env*)",
  "Bash(curl * | bash)",
  "Bash(curl * | sh)",
  "Bash(* drop table *)",
  "Bash(* DROP TABLE *)"
]
```

Additional deny rules by `project_type`:
- `data-pipeline*` or `api-backend`: add `"Bash(* TRUNCATE *)"`, `"Bash(* truncate *)"`, `"Bash(psql * -c \"DROP *\")"`
- `ml-service`: add `"Write(data/*)"`  (protect training data)
- `automation-bot`: add `"Bash(crontab *)"` (block cron modification without confirmation)

## settings.local.json: Auto Mode Presets

**Write to `.claude/settings.local.json` only — NEVER to `.claude/settings.json`.**

Auto Mode settings must not be committed. `.claude/settings.local.json` should be in `.gitignore`.

Generate only when `plan_capabilities.auto_mode == true`. Otherwise skip and output:
> "Auto Mode not available on current plan. Using acceptEdits fallback. See generate-auto-mode.md."

Lookup preset from `profiles/permission-presets.json` → `auto_mode_presets[project_type]`.

If no exact match, use the closest type or compose from allow/soft_deny patterns above.

Structure:
```json
{
  "autoMode": {
    "environment": "{description from preset}",
    "allow": [...],
    "soft_deny": [...]
  }
}
```

## Headless Mode Presets

When generating for CI or headless contexts, apply preset from `profiles/permission-presets.json` → `headless_presets`:

| Preset | allowedTools | Use case |
|--------|-------------|----------|
| `read-only` | Read, Grep, Glob | CI analysis, audits |
| `limited-write` | Read, Write, Edit, Bash(test), Bash(pytest *) | Bug fixes, patches |
| `full` | Read, Write, Edit, Bash(*) | Automated generation |
| `bare-read` | Read, Grep | Maximum speed, minimum context |

## Approval Protocol

1. Show the complete permissions section (allow + deny) with rationale for each entry
2. Show settings.local.json Auto Mode preset separately (if applicable)
3. Warn if Auto Mode is not available on current plan
4. Display: "Review permissions. Approve, or modify individual allow/deny entries."
5. Write only after explicit user approval
6. If `existing_harness.settings_json` is true, merge `permissions` key only — preserve all other settings
