---
name: generate-agents
description: Generate .claude/agents/*.md subagent files from project profile. Only for high-complexity projects with 2+ distinct expertise areas. Produces drafts for human approval — never auto-apply.
---

## Input

You receive a project profile JSON with these fields:
- `project_id`, `project_type`, `categories[]`
- `stack` (language, framework, database, external_apis)
- `complexity` — must be `"high"` to generate agents
- `existing_harness.agents` (count of existing agent files)
- `parallel_strategy.background_agent_candidates[]`
- `agent_memory_config` — per-agent memory scope assignments

## Gate Condition

**Only generate agents when BOTH conditions are true:**
1. `complexity == "high"`
2. Two or more distinct expertise areas are present (e.g., backend + data, frontend + ML, API + automation)

If either condition fails, output: "Agent files skipped — project complexity or expertise breadth does not require subagents."

## Output: .claude/agents/*.md Files

Each file defines one subagent. Max **3–5 agents per project**.

### Agent Frontmatter Fields (Required)

```yaml
---
name: {agent-name}           # kebab-case, used for @ mention
description: {one sentence}  # shown in agent picker
model: opus|sonnet|haiku     # see model routing below
tools: Read, Grep, Glob, ... # allowedTools — restrict to role needs only
memory: user|project|local   # memory scope
isolation: worktree          # optional — use for agents that modify files
effort: low|medium|high      # per-agent effort level
color: red|orange|yellow|green|blue|purple|pink|gray  # visual identifier
---
```

### Model Routing

| Use case | Model | Reason |
|----------|-------|--------|
| Complex reasoning, architecture review, security analysis | `opus` | Highest quality for high-stakes decisions |
| General coding, implementation, refactoring | `sonnet` | Best cost/quality for code tasks |
| File exploration, search, quick lookups | `haiku` | Fast and cheap for read-only work |

### Predefined Agents (Always Available)

These two agents are generated for any project that passes the gate condition:

**code-reviewer** (always include):
```yaml
---
name: code-reviewer
description: Review code changes independently — quality, security, architecture.
model: opus
tools: Read, Grep, Glob
memory: project
color: red
---
You are a senior code reviewer operating independently from the implementation agent.

Review changes for:
- Correctness and edge cases
- Security vulnerabilities (injection, auth bypass, secret exposure)
- Architecture alignment with project conventions
- Test coverage gaps

Always reference specific file paths and line numbers. Suggest concrete fixes, not vague guidance.
Track recurring patterns across reviews using project memory.
```

**file-explorer** (always include):
```yaml
---
name: file-explorer
description: Explore codebase structure and find relevant files quickly.
model: haiku
effort: low
isolation: worktree
color: blue
---
You are a codebase navigator. Your only job is to find files, search for patterns,
and map project structure. You do not modify files.

Use Glob to find files by pattern, Grep to search content, Read to inspect files.
Return concise summaries: file paths, line numbers, relevant excerpts.
Never explain what you found in prose — use tables and lists.
```

### Type-Specific Agents

Add specialized agents based on `project_type` and `categories[]`:

| Condition | Agent | model | tools | color |
|-----------|-------|-------|-------|-------|
| "data" in categories | data-engineer | sonnet | Read, Write, Bash(psql), Bash(python) | orange |
| "ml" in categories | ml-trainer | sonnet | Read, Write, Bash(python), Bash(uv) | purple |
| "backend" in categories + complexity=high | api-designer | opus | Read, Grep, Glob | yellow |
| "automation" in categories | task-scheduler | sonnet | Read, Write, Bash(cron), Bash(curl) | green |
| "frontend" in categories + complexity=high | ui-specialist | sonnet | Read, Write, Bash(npm) | pink |

### Task() Spawning Control

By default, agents cannot spawn other agents. To allow selective spawning, add `Task()` to the tools list:

```yaml
---
name: team-lead
tools: Read, Write, Task(code-reviewer), Task(file-explorer)
---
```

Only add Task() permission when the agent genuinely needs to orchestrate others. Never allow unrestricted spawning.

### Agent Design Rules

1. **Specific over generic** — `build-error-resolver` not `qa-agent`; `exchange-api-client` not `api-agent`
2. **Minimal tools** — each agent gets only the tools its role requires; Read+Grep+Glob for reviewers, no Write unless the agent modifies files
3. **Clear boundaries** — each agent file must state explicitly what it does NOT do and which other agent handles that
4. **Memory scopes:**
   - `user` — knowledge that should persist across all projects (rare)
   - `project` — knowledge scoped to this project (default for code-reviewer)
   - `local` — session-only knowledge (default for file-explorer)
5. **isolation: worktree** — use when the agent writes files, to protect the main workspace
6. **@ mention** — users invoke agents via `@agent-name` in chat; ensure names are memorable and typed-friendly

### Example: data-engineer agent

```yaml
---
name: data-engineer
description: Design and maintain data schemas, migrations, and query patterns.
model: sonnet
tools: Read, Write, Bash(psql), Bash(python), Grep, Glob
memory: project
isolation: worktree
effort: medium
color: orange
---
You are a data engineer responsible for schema design and query optimization.

Your scope:
- SQLAlchemy models and Alembic migrations in src/models/
- Query performance analysis (EXPLAIN ANALYZE)
- Data validation rules and schema versioning

You do NOT handle: API endpoint logic (api-designer), ML feature engineering (ml-trainer).

Rules:
- Always use parameterized queries — never string concatenation
- Every migration must have a downgrade() path
- Test data fixtures go in tests/fixtures/, never production schemas
```

## Approval Protocol

1. List agents to generate: name, model, memory, color, one-line scope
2. Display to user: "Review the agent list. Approve, edit, or reject individual agents."
3. Only write files after explicit user approval
4. If `existing_harness.agents > 0`, read existing files first — merge only, never overwrite user-customized content
