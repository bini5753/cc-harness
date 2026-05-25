---
name: recommend-tools
description: Recommend MCP servers and CLI tools based on project profile. Follows CLI-first principle and 4-step decision tree. Produces recommendations for human approval — never auto-configure.
---

## Input

You receive a project profile JSON with these fields:
- `project_type`, `categories[]`
- `stack` (language, framework, database, external_apis)
- `patterns[]`
- `existing_harness.mcp[]` — already configured MCP servers

Reference `profiles/mcp-cli-map.json` for service → CLI/MCP mappings.

## Decision Tree (Apply in Order)

For each external service or capability the project needs, apply this 4-step tree:

```
Step 1: Is there a CLI that Claude already knows well?
  (gh, docker, psql, mysql, redis-cli, kubectl, aws, gcloud, sentry-cli, curl+jq)
  → YES → Recommend CLI. Stop here.
  → NO  → Go to Step 2.

Step 2: Is there an MCP server for this service with ≤10 tools?
  → YES → Recommend MCP server.
  → NO (>10 tools or no MCP) → Recommend lightweight CLI wrapper. Go to Step 3.

Step 3: Can the task be done via direct API call?
  → YES → Recommend: Bash + curl + jq (show example command).
  → NO  → Go to Step 4.

Step 4: Can Computer Use solve this? (Last resort only)
  → YES → Recommend Computer Use with explicit warning: slow, expensive, not for sensitive apps.
  → NO  → Output: "This integration is not currently automatable."
```

## CLI-First Mappings (from mcp-cli-map.json)

Always prefer CLI for these services:

| Service | CLI Tool | Install | Notes |
|---------|----------|---------|-------|
| GitHub | `gh` | `brew install gh` | PR, issues, releases, Actions |
| Docker | `docker` | Docker Desktop | Full container lifecycle |
| PostgreSQL | `psql` | `brew install postgresql` | Direct queries + schema |
| MySQL | `mysql` | `brew install mysql` | Direct queries |
| Redis | `redis-cli` | `brew install redis` | Key inspection, flush |
| Kubernetes | `kubectl` | `brew install kubectl` | Pods, logs, deploys |
| AWS | `aws` | `brew install awscli` | S3, Lambda, ECS, etc. |
| GCP | `gcloud` | GCP SDK installer | All GCP services |
| Sentry | `sentry-cli` | `npm i -g @sentry/cli` | Releases, source maps |
| Elasticsearch | `curl + jq` | built-in | REST API direct calls |

## MCP Servers (Use When CLI Unavailable or Insufficient)

Prefer MCP for these services (no good CLI alternative):

| Service | MCP Server | Max Tools | Notes |
|---------|-----------|-----------|-------|
| Slack | slack | ≤10 | Messaging, channels, search |
| Jira | jira | ≤10 | Issues, sprints, boards |
| Datadog | datadog | ≤10 | Metrics, monitors, logs |
| PostgreSQL (schema exploration) | postgres | ≤10 | Schema-aware queries alongside psql |
| MySQL (schema exploration) | mysql | ≤10 | Use alongside mysql CLI |

## Budget Rules

- **Max 5 MCP servers** connected simultaneously (context budget constraint)
- MCP context cost: each connected server consumes tokens on every request
- **Deferred Tool Search** reduces MCP context: tools only load when searched — still prefer CLI
- If a project needs >5 MCP servers, prioritize by usage frequency; defer the rest

## Security: Blocking Untrusted Servers

When a project uses third-party or unverified MCP servers, add `deniedMcpServers` to `.claude/settings.json`:

```json
{
  "deniedMcpServers": ["untrusted-server-name", "unverified-data-source"]
}
```

Flag any MCP server not from a known vendor for user review before adding.

## Computer Use (Step 4 — Last Resort)

Only recommend when Steps 1–3 all fail. Include this warning in the recommendation:

> Computer Use is significantly slower and more expensive than CLI or MCP alternatives.
> Sensitive applications (banking, password managers, system preferences) are blocked by default.
> Use only when no programmatic interface exists.

Example valid use cases: legacy desktop apps with no API, browser automation for sites that block headless browsers.

## Output Format

For each recommended tool:

```
### {Service Name}

**Method:** CLI / MCP / curl+jq / Computer Use
**Tool:** {tool name or server name}
**Install:** {one-line install command}
**Usage example:**
  {short example showing typical command or configuration}
**Reason:** {one sentence — why this method over alternatives}
```

## Project-Type Tool Sets

Seed recommendations based on `project_type` before applying the decision tree:

| project_type | Auto-include |
|-------------|-------------|
| api-backend | gh (CI/CD), docker (containers) |
| web-frontend | gh (CI/CD), docker (optional) |
| data-pipeline / data-pipeline-realtime | psql or mysql (per stack.database), redis-cli (if redis in stack) |
| ml-service | gh (model versioning via releases), docker (training containers) |
| automation-bot | gh (workflow triggers), slack MCP (if notifications needed) |
| fullstack | gh, docker, psql or mysql |
| content-agent | gh (content PRs), slack MCP (publishing notifications) |

Apply decision tree for `stack.external_apis[]` after seeding project-type defaults.

## Approval Protocol

1. List all recommended tools with method (CLI/MCP/curl/Computer Use) and install command
2. Show total MCP server count — warn if approaching 5-server limit
3. Display: "Review the tool recommendations. Approve to add install instructions to PROGRESS.md, or reject individual items."
4. Only write configuration after explicit user approval
