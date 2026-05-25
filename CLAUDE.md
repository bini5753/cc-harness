# cc-harness

**Version:** 0.1.0 | **Stack:** Shell (POSIX) + Python 3 | **Registry:** `~/.claude/harness-registry`

## What

cc-harness is an auto-evolving environment bootstrapper for Claude Code projects. It profiles your
project, generates a tuned Claude Code setup (CLAUDE.md, hooks, agents, permissions, guardrails,
context budget), then keeps that setup improving over time — scouting new tools, propagating
improvements across all your projects, and learning from session metrics.

## Quick Start

```bash
./setup.sh                                     # First-time setup (creates registry dir)
/harness init "describe your project here"     # Bootstrap a project environment
/harness audit                                 # Audit current project's harness gaps
sh tests/run-all.sh                            # Run the full test suite
```

## Commands

```bash
# Core harness lifecycle
/harness init "description"    # Profile project → generate full Claude Code environment
/harness audit                 # Gap analysis, context efficiency, improvement suggestions
/harness rollback              # Restore from snapshot

# Discovery & propagation
/harness scout                 # Scan 10 sources for new tools/methodologies
/harness propagate             # Push approved updates to all registered projects

# Session & context
/harness learn                 # Collect session metrics → auto-improve profile
/harness context               # Analyze context budget, suggest optimizations
/harness catchup               # Restore state between sessions

# Automation & cloud
/harness auto-mode             # Configure Auto Mode environment (Team plan+)
/harness schedule              # Set up /loop + Scheduled Tasks + Cloud Tasks
/harness ci-setup              # Generate GitHub Actions workflow
/harness auto-fix              # Configure Cloud Auto-Fix

# Management
/harness cost                  # Model routing + cost analysis
/harness parallel              # Parallel execution planning + worktrees
/harness export / import       # Portable harness snapshots
/harness migrate               # Registry schema migration
/harness uninstall             # Clean removal

# Shell utilities (direct)
sh checker/preflight.sh <project_dir>           # 20-item preflight check
sh checker/auto-fix.sh <project_dir>            # Auto-fix common issues
sh checker/snapshot.sh create <project_dir>     # Save snapshot
sh propagator/propagate.sh --dry-run            # Preview propagation
sh orchestrator/workflow.sh status <dir>        # Harness health
```

## Architecture

```
cc-harness/
├── SKILL.md              # Skill entry point — /harness command routing table
├── core/                 # Registry, profiler, context budget, cost tracker, guardrails
├── bootstrapper/         # 13 generator prompts (CLAUDE.md, hooks, agents, permissions…)
├── checker/              # Preflight (20 checks), auto-fix, snapshot CRUD
├── scout/                # Source scanner, pattern detector, eval runner (10 sources)
├── propagator/           # Cross-project update queue, conflict check, backup
├── learner/              # Session metrics collector, profile updater, suggest
├── context/              # Budget analyzer, compact manager, session bridge
├── orchestrator/         # Workflow orchestrator, parallel planner, worktree, cost
├── automation/           # Auto Mode generator, schedule generator, permission analyzer
├── cloud/                # GitHub Action generator, Cloud Tasks generator, code-review advisor
├── lifecycle/            # Export, import, changelog, sanitize, uninstall
├── commands/             # 22 /harness subcommand prompt files
├── profiles/             # base.json, 6 project-type defaults, permission presets
└── tests/                # 20 test suites (Phase 1-11 smoke tests)
```

`SKILL.md` is the entry point — Claude Code loads it and routes `/harness <subcommand>` calls to
the matching prompt file under `commands/`. The registry at `~/.claude/harness-registry` stores
per-project profiles, update queues, snapshots, and metrics.

## Key Files

```
SKILL.md                              Skill definition + 22-command routing table
core/registry.sh                      Registry init/read/write/lock/snapshot (POSIX)
core/profiler.sh                      Directory analysis → project-type detection → profile JSON
core/project-types.json               10 project type definitions with file signatures
commands/harness-init.md              12-step init orchestration with approval gate
checker/preflight.sh                  20-item preflight validation (--json output)
scout/sources.json                    10 scout source definitions (npm/pip/MCP/GitHub Actions…)
propagator/propagate.sh               Update queue → backup → apply → verify across projects
profiles/defaults/                    6 project-type profiles (api-backend, web-frontend, ml…)
tests/run-all.sh                      Runs all test-*.sh suites
```

## Configuration

All configuration is via environment variables. See `.env.example`:

| Variable | Required | Description |
|---|---|---|
| `HARNESS_REGISTRY_DIR` | No | Registry location (default: `~/.claude/harness-registry`) |
| `ANTHROPIC_API_KEY` | Cloud/CI only | Required by generated GitHub Actions workflows |
| `GITHUB_TOKEN` | Cloud/CI only | Required by cloud task generators |
| `CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS` | No | Enable Agent Teams (supported plans) |

## Prerequisites

- `jq` — JSON processing (`brew install jq` / `apt-get install jq`)
- `python3` — Profile resolution, cost tracking, automation generators
- Claude Code — For running `/harness` commands

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md).
