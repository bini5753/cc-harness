---
name: generate-guardrails
description: Generate project-specific guardrail rules in the registry. Global rules R01-R07 are already present — only generate type-specific and custom rules. Produces drafts for human approval — never auto-apply.
---

## Input

You receive a project profile JSON with these fields:
- `project_id`, `project_type`, `categories[]`
- `stack` (language, framework, database, external_apis)
- `patterns[]`, `complexity`
- `existing_harness.guardrails_custom` (boolean — custom rules already exist)

## Output

1. `guardrails/type-rules/TYPE.json` — type-specific rules (shared across all projects of this type)
2. `guardrails/custom-rules/PROJECT_ID.json` — project-specific rules

## Do NOT Duplicate Global Rules

The following rules are already registered globally (R01–R07). Never regenerate them:
- R01: Dangerous command block (rm -rf, DROP TABLE, git push --force)
- R02: Secret exposure prevention (.env, API keys in output)
- R03: Prompt injection detection (IGNORE PREVIOUS INSTRUCTIONS patterns)
- R04: Stop hook active guard (infinite loop prevention)
- R05: Anti-Rationalization Gate (completion claims without evidence)
- R06: Auto Mode denial logging (PermissionDenied event capture)
- R07: Subagent cost gate (max concurrent agents enforcement)

## Rule Schema

Each rule must follow this structure:
```json
{
  "id": "R{number}",
  "description": "One sentence — what this rule prevents or enforces",
  "event": "PreToolUse|PostToolUse|Stop|SessionStart|PermissionDenied|TaskCreated",
  "matcher": "tool name or regex pattern (null for all tools)",
  "condition": "pattern or expression that triggers this rule",
  "action": "warn|block",
  "severity": "low|medium|high|critical"
}
```

All rules are declarative JSON, resolved by `core/guardrail-resolver.py`.

## Type-Specific Rules

Generate these rules based on `project_type` and `categories[]`:

### data-pipeline / data-pipeline-realtime

File: `guardrails/type-rules/data-pipeline.json`

Rules to include:
- **DB Write Protection**: Block direct `UPDATE`/`DELETE` without `WHERE` clause (severity: critical)
- **Production API Guard**: Warn when non-localhost URL appears in Bash commands (severity: high)
- **SELECT * Limiter**: Warn on `SELECT *` without `LIMIT` in query strings (severity: medium)
- **Schema Migration Gate**: Block Alembic downgrade commands without explicit confirmation (severity: high)

### api-backend

File: `guardrails/type-rules/api-backend.json`

Rules to include:
- **Auth Middleware Check**: Warn when writing endpoint files without importing auth middleware (severity: high)
- **Production DB Guard**: Block psql/mysql commands targeting production host patterns (severity: critical)
- **SQL Injection Sentinel**: Warn on string-concatenated SQL patterns (`"SELECT" + var`, f-string SQL) (severity: critical)
- **Secret in Response**: Block writing API responses that include token/password fields unmasked (severity: high)

### ml-service

File: `guardrails/type-rules/ml-service.json`

Rules to include:
- **Training Data Protection**: Block Write/Edit operations targeting `data/raw/` or `data/train/` paths (severity: critical)
- **Model Deployment Guard**: Warn when overwriting files in `models/production/` (severity: high)
- **GPU Allocation Warn**: Warn on `CUDA_VISIBLE_DEVICES=*` assignments that allocate all GPUs (severity: medium)
- **Experiment Tracking**: Warn when training scripts run without experiment tracking (mlflow/wandb) import (severity: low)

### automation-bot

File: `guardrails/type-rules/automation-bot.json`

Rules to include:
- **Cron Modification Block**: Block `crontab -e` and direct cron file edits without confirmation (severity: high)
- **Loop Termination Guard**: Warn on infinite loop patterns without break conditions (severity: high)
- **Rate Limit Enforcement**: Warn when external API calls appear in loops without rate limiting (severity: medium)

### web-frontend

File: `guardrails/type-rules/web-frontend.json`

Rules to include:
- **Bundle Size Guard**: Warn when adding imports from packages >100KB without tree-shaking (severity: medium)
- **Publish Guard**: Block `npm publish` commands (severity: critical)
- **Env Variable Exposure**: Warn when `process.env.*` values are logged or returned in responses (severity: high)

## Custom Project Rules

File: `guardrails/custom-rules/PROJECT_ID.json`

Generate custom rules for project-specific constraints identified in `patterns[]`:
- For each unusual pattern (e.g., "exchange-api", "real-money-transactions", "hipaa-data"), create a corresponding guard
- Severity: set to `high` or `critical` for financial/medical/PII data patterns
- Use `warn` action by default; use `block` only for irreversible operations

## Approval Protocol

1. List all rules to generate: id, description, action, severity
2. Highlight any `block` action rules — these require explicit user confirmation
3. Display: "Review guardrail rules. Approve, modify actions/severity, or reject individual rules."
4. Write only after explicit user approval
5. If `existing_harness.guardrails_custom` is true, read existing rules first — merge by id, never overwrite user-modified rules
