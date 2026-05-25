---
name: generate-rules
description: Generate .claude/rules/*.md files for domain-specific rules that overflow CLAUDE.md's 60-line cap.
---

## Input

You receive:
- `project_type`, `categories[]`, `stack`, `patterns[]` from the project profile
- `overflow_domains[]` — domains that exceeded CLAUDE.md line budget (from generate-claude-md)
- Existing `.claude/rules/` files (if any — merge, never overwrite user content)

## Output: .claude/rules/*.md Files

Each file is a focused rule set for one domain. **Max 50 lines per file.**

### Standard Rule Files

Generate based on `categories[]` and `project_type`:

| File | When to generate | Content focus |
|------|-----------------|---------------|
| `security.md` | Always | API key handling, auth patterns, injection prevention, secret management |
| `testing.md` | Always | Test patterns, mocking strategy, coverage rules, fixture conventions |
| `architecture.md` | complexity = "high" | Module boundaries, dependency flow, layer rules |
| `api-conventions.md` | "backend" or "api" in categories | Endpoint naming, error format, versioning, pagination |
| `data-handling.md` | "data" in categories | Schema validation, migration rules, query patterns |
| `frontend.md` | "frontend" in categories | Component structure, state management, accessibility |
| `ml-pipeline.md` | "ml" in categories | Model versioning, experiment tracking, data splits |
| `automation.md` | "automation" in categories | Scheduling rules, retry logic, failure alerting |
| `performance.md` | "realtime" in project_type | Latency budgets, caching strategy, connection pooling |

### Rule File Format

```markdown
# {Domain} Rules

{2-3 sentences of context for this domain.}

## Rules

- Rule 1: concise, actionable instruction
- Rule 2: ...

<important if="editing files in {relevant_path}/">
Critical rule that applies only to this path.
</important>

## Anti-patterns

- Do NOT: specific thing to avoid
- Instead: what to do
```

### Generation Rules

1. Only generate files for domains relevant to the project — never create empty/generic files
2. Rules must be **actionable** — "use parameterized queries" not "be careful with SQL"
3. Use `<important if="...">` for path-scoped rules that Claude should prioritize contextually
4. If `existing_harness.rules_files > 0`, read existing files first and merge (user content preserved)
5. Each rule file must be self-contained — no cross-references between rule files
6. Stack-specific: derive rules from `stack.language` and `stack.framework` (e.g., Python gets type hint rules, TypeScript gets strict mode rules)

### Approval

Display the list of rule files to generate with a summary of each.
Apply only after user confirms. User may select a subset or request edits.
