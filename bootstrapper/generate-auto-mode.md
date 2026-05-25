---
name: generate-auto-mode
description: Generate Auto Mode profile in .claude/settings.local.json. Checks plan capability first — Team plan only as of 2026-04-03. Provides acceptEdits fallback when Auto Mode is unavailable. Produces drafts for human approval — never auto-apply.
---

## Input

You receive a project profile JSON with these fields:
- `project_id`, `project_type`, `categories[]`
- `stack` (language, framework)
- `plan_capabilities.auto_mode` — boolean, from plan-capability-checker.py output
- `plan_capabilities.plan_name` — current plan name for user-facing messages
- `permission_strategy.recommended_mode` — current permission stage
- `existing_harness.settings_local` (boolean)

Reference `profiles/permission-presets.json` → `auto_mode_presets` for type-specific presets.

## Plan Capability Check (Always First)

Before generating anything, check `plan_capabilities.auto_mode`.

If `false`:
```
Auto Mode is not available on the current plan ({plan_name}).
As of 2026-04-03, Auto Mode requires Team plan.

Fallback: Using acceptEdits mode.
- Claude will propose edits and await approval for Write/Edit operations
- Bash commands matching allow rules run automatically
- All other operations require explicit confirmation

No settings.local.json Auto Mode section will be generated.
Proceeding with acceptEdits configuration in settings.json.
```

Stop here if Auto Mode is unavailable. Do not generate settings.local.json.

## Output (When Auto Mode Available)

**Write to `.claude/settings.local.json` ONLY.**

`.claude/settings.local.json` must be in `.gitignore` — it contains environment-specific trust settings that should never be committed.

```json
{
  "autoMode": {
    "environment": "{environment description}",
    "allow": [...],
    "soft_deny": [...]
  }
}
```

## Per-Type Auto Mode Assessment

Evaluate suitability before generating. Show this assessment to the user:

| project_type | Suitability | Notes |
|-------------|-------------|-------|
| `web-frontend` | Suitable | Low blast radius; npm commands are predictable |
| `api-backend` | Caution | DB access in allow rules; production guards essential |
| `data-pipeline*` | Caution | Streaming/prod API access risk; limit to dev/test env |
| `automation-bot` | Not recommended | Cron/scheduler modifications have wide system impact |
| `ml-service` | Caution | GPU resources and training data require protection |

For `automation-bot`: output a prominent warning and require explicit override before generating.

## Environment Description

The `environment` field is a trust declaration. Write it as a clear, honest description of the operating context. Claude will use this to calibrate trust.

Rules for writing a good environment description:
- State what the project does and what environment it runs in
- Explicitly mention what is NOT allowed (production access, secret modification)
- Keep it under 3 sentences

Example for `api-backend`:
> "Backend API development environment. Local PostgreSQL and Docker containers are accessible. Production database, secrets, and deployment pipelines are out of scope."

## allow and soft_deny Rules

Load from `profiles/permission-presets.json` → `auto_mode_presets[project_type]`.

If no preset exists for the type, compose from these principles:
- `allow`: tools and commands Claude needs to complete the project's primary work
- `soft_deny`: operations that are risky but not always wrong — Claude should pause and confirm

`soft_deny` is not a hard block. It signals to the Auto Mode classifier to pause and ask before proceeding. Use it for:
- Production environment access
- Secret/credential file modification
- Schema-altering DB operations
- Deployment and publish commands

## Validation Step

After generating, instruct Claude to run:
```bash
claude auto-mode critique
```

This validates the environment description and allow/soft_deny rules for consistency. If critique returns warnings, address them before presenting to user.

## Merge Rules

If `existing_harness.settings_local` is true:
1. Read existing `.claude/settings.local.json`
2. Merge only the `autoMode` key
3. Never overwrite user-modified `environment` descriptions
4. Preserve any user-added allow/soft_deny entries

## Approval Protocol

1. Show the per-type suitability assessment
2. Display the full settings.local.json Auto Mode block
3. Highlight soft_deny entries and explain what each prevents
4. Confirm `.gitignore` includes `.claude/settings.local.json`
5. Display: "Review Auto Mode config. Pay attention to soft_deny rules — these determine when Claude pauses for confirmation."
6. Write only after explicit user approval
