---
name: generate-parallel
description: Generate Agent Teams, /batch, and parallel execution configuration from project profile. Only enables Agent Teams when Opus 4.6 access is confirmed. Produces drafts for human approval — never auto-apply.
---

## Input

You receive a project profile JSON with these fields:
- `project_id`, `project_type`, `categories[]`
- `stack` (language, framework, database)
- `complexity` — gate condition for parallel strategies
- `plan_capabilities.agent_teams` — confirmed Opus 4.6 access (boolean)
- `parallel_strategy.background_agent_candidates[]` — tasks identified as parallelizable
- `monorepo` (boolean) — affects worktree configuration
- `existing_harness.parallel_config` (boolean)

## Complexity Escalation: 3 Levels

Apply the minimum level needed for the task:

```
Level 1: Subagent (Task tool)
  → Single independent task, same session
  → No file isolation needed
  → Cost: ~1x token overhead

Level 2: Background Agent
  → Task that can run while main session continues
  → Max 3 concurrent (enforced by task-gate.sh hook)
  → Moderate file isolation via worktree

Level 3: Agent Teams
  → Multiple coordinated agents on complex multi-file refactoring
  → REQUIRES confirmed Opus 4.6 access
  → Cost: ~7x token overhead — use only when truly necessary
  → Each agent gets dedicated worktree
```

**Agent Teams gate:** Only generate Agent Teams config when `plan_capabilities.agent_teams == true`. If false, output:
> "Agent Teams unavailable (Opus 4.6 not confirmed). Using background agents as fallback. Max concurrent: 3."

## Output: parallelStrategy Section in .claude/settings.json

```json
{
  "parallelStrategy": {
    "maxConcurrentAgents": 3,
    "isolation": "worktree",
    "agentTeams": {
      "enabled": false,
      "model": "opus",
      "threshold": "complex multi-file refactoring with 3+ independent modules"
    },
    "batch": {
      "enabled": true,
      "maxBatchSize": 10
    }
  }
}
```

Set `agentTeams.enabled` to `true` only when `plan_capabilities.agent_teams == true`.

## Worktree Configuration

Use `isolation: "worktree"` for agents that modify files to prevent conflicts with the main workspace.

For monorepo projects (`monorepo == true`), add sparse-checkout to reduce worktree size:

```json
{
  "worktree": {
    "sparsePaths": [
      "packages/{relevant_package}/",
      "shared/",
      "tsconfig.json",
      "package.json"
    ]
  }
}
```

Derive `sparsePaths` from the project's directory structure. Only include the packages/modules the agent actually needs.

## /batch Command Integration

/batch enables bulk operations across multiple files or items.

Generate `/batch` configuration for these use cases:

| project_type | Parallelizable /batch operations |
|-------------|----------------------------------|
| `web-frontend` | Component generation, test file stubs, CSS module creation |
| `api-backend` | Endpoint scaffolding, migration file generation, test generation |
| `data-pipeline*` | Collector stubs, processor modules, schema files |
| `ml-service` | Dataset split scripts, experiment config files, evaluation scripts |
| `automation-bot` | Job definitions, scheduler configs, alert rules |
| `fullstack` | Frontend component + backend endpoint pairs |

Add `/batch` to commands list with the parallelizable operations specific to this project's stack.

## Type-Specific Parallelizable Modules

Based on `parallel_strategy.background_agent_candidates[]`, identify which project modules can run in parallel:

| project_type | Background-safe modules |
|-------------|------------------------|
| `api-backend` | Test suite (pytest/jest), linting, type checking, documentation generation |
| `data-pipeline*` | Each collector is independent; processor modules by data source |
| `ml-service` | Data preprocessing, feature engineering, model evaluation |
| `web-frontend` | Component testing, bundle analysis, accessibility audit |
| `automation-bot` | Job health checks, log analysis, metric collection |

Generate a `parallelModules[]` list in the config documenting which tasks are safe to run concurrently.

## Cost Warning

Include this in generated config as a comment:
```
// Agent Teams: ~7x token cost vs single-agent. Use only for:
//   - Refactoring 3+ independent modules simultaneously
//   - Parallel test generation across multiple packages
//   - Concurrent documentation + implementation tasks
// Background agents: ~1.5x overhead. Preferred for most parallel work.
```

## Approval Protocol

1. Show parallel strategy configuration with level rationale (Subagent / Background / Agent Teams)
2. If Agent Teams enabled, highlight the ~7x cost multiplier and gate conditions
3. List identified parallelizable modules from the profile
4. Show worktree sparsePaths if monorepo
5. Display: "Review parallel execution config. Approve, adjust levels, or disable Agent Teams."
6. Write only after explicit user approval
7. If `existing_harness.parallel_config` is true, merge only — preserve user's existing configuration
