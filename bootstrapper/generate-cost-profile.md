---
name: generate-cost-profile
description: Generate cost management configuration including model routing, effort levels, cost gates, and /usage integration. Produces drafts for human approval — never auto-apply.
---

## Input

You receive a project profile JSON with these fields:
- `project_id`, `project_type`, `categories[]`
- `stack` (language, framework)
- `complexity` — affects effort level defaults
- `plan_capabilities.batch_api` — whether 50% discount batch API is available
- `cost_estimate` from profile (primary_model, fallback_model, effort_level)
- `existing_harness.cost_config` (boolean)

## Output

`costProfile` section in `.claude/settings.json`

## Model Routing

Route tasks to the appropriate model based on task type:

| Task type | Model | Reason |
|-----------|-------|--------|
| Architecture review, security audit, complex reasoning | `opus` | Highest quality for high-stakes decisions |
| Implementation, refactoring, test writing, bug fixing | `sonnet` | Best cost/quality ratio for coding tasks |
| File exploration, search, quick lookups, simple reads | `haiku` | Fast and cheap for read-only and low-stakes work |

Generate routing rules in the config:
```json
{
  "costProfile": {
    "modelRouting": {
      "review": "opus",
      "architecture": "opus",
      "coding": "sonnet",
      "refactoring": "sonnet",
      "exploration": "haiku",
      "search": "haiku"
    }
  }
}
```

## Effort Level Control

Map effort levels to commands and agent types:

| Effort | Token multiplier | Use for |
|--------|-----------------|---------|
| `low` | ~0.5x | Status checks, searches, quick reads |
| `medium` | ~1x | Standard coding tasks |
| `high` | ~2x | Complex implementation, architecture decisions |

Set default from `complexity`:
- `complexity == "low"` → default effort: `low`
- `complexity == "medium"` → default effort: `medium`
- `complexity == "high"` → default effort: `high`

## Auto Mode Classifier Overhead

When Auto Mode is enabled, each tool call incurs approximately 5% classifier overhead for permission evaluation. Include this in cost estimates:

```json
{
  "costProfile": {
    "autoModeOverhead": "~5% per tool call when Auto Mode active"
  }
}
```

## /loop Cost Model

Each /loop iteration is an independent token consumption event — context does not carry over between iterations. Budget accordingly:

- Minimum interval: 5 minutes (enforced by cc-harness)
- Each iteration: treated as a fresh session start
- Recommended: keep /loop prompts concise (< 500 tokens input) to control per-iteration cost
- For long-running loops: use `haiku` model to minimize cost

```json
{
  "costProfile": {
    "loopCost": {
      "iterationModel": "haiku",
      "minIntervalMinutes": 5,
      "maxDailyIterations": 288
    }
  }
}
```

## /usage Integration

Track real-time cost via `/usage` command integration:

```json
{
  "costProfile": {
    "usageTracking": {
      "enabled": true,
      "metricsFile": ".claude/metrics/session-cost.jsonl",
      "reportCommand": "/cost-check"
    }
  }
}
```

Cost data is collected by Stop hook (session-end.sh) and queryable via /cost-check command.

## Cost Gates

Generate warning thresholds based on project type and expected usage:

| project_type | Session warn threshold | Daily warn threshold |
|-------------|----------------------|---------------------|
| `web-frontend` | $2.00 | $10.00 |
| `api-backend` | $3.00 | $15.00 |
| `data-pipeline*` | $5.00 | $25.00 |
| `ml-service` | $8.00 | $40.00 |
| `automation-bot` | $2.00 | $10.00 |
| default | $2.00 | $10.00 |

```json
{
  "costProfile": {
    "gates": {
      "sessionWarnThresholdUSD": 2.00,
      "dailyWarnThresholdUSD": 10.00,
      "action": "warn"
    }
  }
}
```

Use `"action": "warn"` always — never block (Claude should alert, not stop working).

## Batch API (50% Discount)

When `plan_capabilities.batch_api == true`, recommend Batch API for bulk operations:

```json
{
  "costProfile": {
    "batchApi": {
      "enabled": true,
      "discount": "50%",
      "useFor": ["bulk file analysis", "mass test generation", "documentation generation"]
    }
  }
}
```

If not available: `"batchApi": {"enabled": false, "reason": "Not available on current plan"}`.

## Approval Protocol

1. Show full costProfile config with model routing and effort defaults
2. Highlight cost gate thresholds — user may want to adjust for their budget
3. Show batch API availability status
4. Display: "Review cost profile. Adjust thresholds or model routing as needed."
5. Write only after explicit user approval
6. If `existing_harness.cost_config` is true, merge only — preserve user's custom thresholds
