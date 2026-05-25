---
name: generate-claude-md
description: Generate a project's CLAUDE.md file from profile data. Produces a draft for human approval — never auto-apply.
---

## Input

You receive a project profile JSON with these fields:
- `project_id`, `project_type`, `categories[]`
- `stack` (language, framework, database, scheduler, external_apis)
- `patterns[]`, `complexity`
- `existing_harness.claude_md` (boolean), `existing_harness.claude_md_lines`

## Output: CLAUDE.md Draft

Generate exactly **7 sections** in this order. Total must be **60 lines or fewer** (the golden rule).

### Required Sections

1. **Project overview** (1-2 lines) — One-sentence purpose. Include project_type context.
2. **Tech stack** (2-3 lines) — Language, framework, DB, key dependencies. From `stack`.
3. **Key commands** (3-5 lines) — Build, run, test, lint. Derive from stack/framework.
4. **Testing** (2-3 lines) — Test runner, coverage expectations, test location conventions.
5. **Architecture notes** (3-5 lines) — Directory structure, key patterns from `patterns[]`.
6. **Conventions** (3-5 lines) — Naming, formatting, import ordering, commit style.
7. **Important constraints** (2-3 lines) — Security, performance, or domain-specific rules.

### Line Budget Rules

- Hard cap: **60 lines** including blank separator lines.
- Each section gets the line count shown above. Never exceed per-section max.
- If a section needs more detail, add **one** line: `> See .claude/rules/{domain}.md for details`
- Use `<important if="...">` tags for conditional rules that apply only to specific file types:
  ```
  <important if="editing files in src/auth/">
  All auth changes require review — never bypass token validation.
  </important>
  ```
- If `existing_harness.claude_md` is true and under 60 lines, operate in **augment mode**: keep existing content, fill gaps only.

### 3-Stage Separation Principle

| Layer | Purpose | Max size |
|-------|---------|----------|
| CLAUDE.md | Core rules every prompt sees | 60 lines |
| .claude/rules/*.md | Domain-specific detailed rules | 50 lines each |
| .claude/settings.json | Machine-enforceable rules (hooks, permissions) | No line limit |

If the generated draft exceeds 60 lines, move overflow to `.claude/rules/` files.
Never put enforceable rules (formatting, dangerous commands) in CLAUDE.md — those belong in settings.json hooks.

### Example Output (project_type: data-pipeline-realtime, stack.language: python)

```markdown
# Trading Bot Screener

Real-time stock screening bot with data pipeline, cron scheduling, and incremental learning.

## Tech Stack
Python 3.12 / FastAPI / PostgreSQL / APScheduler
External APIs: Binance, Upbit (rate-limit aware)

## Key Commands
- `uv run pytest` — run all tests
- `uv run uvicorn app.main:app --reload` — dev server
- `uv run ruff check .` — lint
- `uv run alembic upgrade head` — apply migrations

## Testing
pytest with async fixtures. Tests in tests/ mirroring src/ structure.
Target coverage: 80%+ on core logic, skip external API integration tests in CI.

## Architecture
src/strategies/ — trading strategy modules (each self-contained)
src/collectors/ — data collection workers (one per exchange)
src/models/ — SQLAlchemy models + Alembic migrations
Pattern: collector -> processor -> strategy -> notifier pipeline

## Conventions
- Type hints on all public functions
- Async-first: use `async def` unless synchronous is required
- Environment variables via pydantic-settings, never hardcoded

## Constraints
- Never call production exchange APIs in tests — use fixtures
- All DB queries must use parameterized statements
> See .claude/rules/security.md for API key handling rules
```

(This example is 32 lines — well within the 60-line cap.)

## Approval Protocol

1. Generate draft based on profile data
2. Display to user with: "Review the CLAUDE.md draft below. Approve, edit, or reject."
3. **Only write the file after explicit user approval**
4. Never allow an agent to modify CLAUDE.md without human review (ETH Zurich finding)

## Overflow Handling

When a section exceeds its line budget:
1. Keep the most critical 2-3 lines in CLAUDE.md
2. Add a reference line: `> See .claude/rules/{domain}.md for details`
3. Pass the overflow content to `generate-rules` for rule file creation
4. Track overflow in the profile: set `overflow_domains[]` for downstream generators
