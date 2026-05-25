# cc-harness

**Auto-evolving environment bootstrapper for Claude Code projects**

cc-harness profiles your project, generates a fully-tuned Claude Code environment (CLAUDE.md,
hooks, agents, permissions, guardrails, context budget), then keeps it improving — scouting
new tools from the ecosystem, propagating updates across all your projects, and learning from
session metrics.

---

## Why it exists

Claude Code power users running multiple projects face a recurring tax: every new project needs
a handcrafted CLAUDE.md, carefully tuned hooks, well-scoped permission profiles, and thought-out
guardrails. When you find a better pattern in one project, you have to manually bring it everywhere.

cc-harness eliminates that tax. One command to bootstrap. A scout layer that watches the
ecosystem for you. A propagator that pushes improvements to every project you register.

---

## Three killer features

**1. Project-type-aware bootstrapping**
Run `/harness init "your description"` in any project. The profiler detects your stack (10 project
types: api-backend, web-frontend, ml-service, data-pipeline, automation-bot, content-agent, and
more), selects the matching profile template, and generates a complete Claude Code environment
in one pass — CLAUDE.md, rules, hooks, agents, permission profile, guardrails, session bridge,
cost profile, and Auto Mode configuration.

**2. Scout layer — ecosystem awareness**
`/harness scout` scans 10 configured sources: npm/PyPI/crates.io/Go module registries, the MCP
server ecosystem, Claude Code /powerup lessons, Code Review availability, GitHub Actions
integrations, and the Anthropic docs. Newly discovered tools go through a 5-axis evaluation
(compatibility, value, cost, risk, maturity) before any recommendation reaches you.

**3. Propagator — cross-project consistency**
`/harness propagate` reads your approved update queue and pushes harness improvements to every
project registered in `~/.claude/harness-registry`. Conflict detection runs before each apply.
Every project gets a backup snapshot first. Dry-run mode shows you exactly what would change.

---

## 12 capabilities

| Phase | Capability | What it does |
|---|---|---|
| 1 | **Foundation** | Registry, guardrail resolver, context budget, cost tracker, 22 commands |
| 2 | **Profiler** | Directory analysis → project-type detection → profile JSON (10 types, 6 defaults) |
| 3 | **Bootstrapper** | 13-generator pipeline: CLAUDE.md, hooks, agents, permissions, guardrails, Auto Mode… |
| 4 | **Preflight checker** | 20-item validation, auto-fix, snapshot CRUD |
| 5 | **Scout** | 10-source scanner, pattern detector, 5-axis eval runner |
| 6 | **Propagator** | Update queue → conflict check → backup → apply across all registered projects |
| 7 | **Learner** | Session metrics collector, profile updater, improvement suggester |
| 8 | **Context manager** | Budget analyzer, compact manager, post-compact verify, session bridge |
| 9 | **Orchestrator** | Workflow engine, parallel planner, worktree manager, cost manager, runaway guard |
| 10 | **Automation engine** | Auto Mode generator, schedule generator, permission denied analyzer |
| 10.5 | **Cloud & CI** | GitHub Action generator, Cloud Tasks generator, code-review advisor |
| 11 | **Lifecycle** | Export/import, changelog, sanitize, uninstall, integration test suite |

---

## Quick start

```bash
git clone https://github.com/bini5753/cc-harness.git
cd cc-harness
./setup.sh
```

`setup.sh` will:
- Verify `jq` and `python3` are installed
- Create `~/.claude/harness-registry` (the global registry)
- Optionally symlink `SKILL.md` into `~/.claude/skills/` to activate `/harness` globally
- Make all shell scripts executable

Then open any project in Claude Code and run:

```bash
/harness init "brief description of what this project does"
```

---

## Prerequisites

- **jq** — `brew install jq` / `apt-get install jq`
- **python3** 3.8+
- **Claude Code** — [claude.ai/code](https://claude.ai/code)

No other runtime dependencies. The harness is implemented entirely in POSIX shell and Python 3
standard library.

---

## All commands

```bash
/harness init "description"    # Bootstrap full environment for current project
/harness audit                 # Gap analysis + improvement suggestions
/harness scout                 # Discover new tools and methodologies
/harness propagate             # Push approved updates to all registered projects
/harness learn                 # Collect session metrics, update profile
/harness context               # Context budget analysis + optimization
/harness catchup               # Restore session state
/harness rollback              # Restore from snapshot
/harness cost                  # Model routing + cost analysis
/harness parallel              # Parallel execution + worktree planning
/harness auto-mode             # Configure Auto Mode (Team plan+)
/harness schedule              # /loop + Scheduled Tasks + Cloud Tasks setup
/harness ci-setup              # Generate GitHub Actions workflow
/harness auto-fix              # Configure Cloud Auto-Fix
/harness export / import       # Portable harness snapshots
/harness migrate               # Registry schema migration
/harness uninstall             # Clean removal
```

---

## Architecture

```
cc-harness/
├── SKILL.md              Entry point — /harness command routing table
├── core/                 Registry, profiler, context budget, cost, guardrails, migrate
├── bootstrapper/         13 generator prompts (CLAUDE.md, hooks, agents, permissions…)
├── checker/              Preflight (20 checks), auto-fix, snapshot CRUD
├── scout/                Source scanner, pattern detector, eval runner
├── propagator/           Cross-project update queue, conflict check, backup
├── learner/              Session metrics, profile updater, improvement suggester
├── context/              Budget analyzer, compact manager, session bridge
├── orchestrator/         Workflow engine, parallel planner, worktree, cost, guard
├── automation/           Auto Mode generator, schedule generator, permission analyzer
├── cloud/                GitHub Action generator, Cloud Tasks generator, advisors
├── lifecycle/            Export, import, changelog, sanitize, uninstall
├── commands/             22 /harness subcommand prompt files
├── profiles/             base.json, 6 project-type defaults, permission presets
└── tests/                20 test suites (Phases 1–11)
```

```
Claude Code session
       │
       ▼
  /harness <cmd>
       │
       ▼
   SKILL.md  ──routes──▶  commands/harness-<cmd>.md
                                    │
                    ┌───────────────┼───────────────────┐
                    ▼               ▼                   ▼
               core/*.sh      bootstrapper/        scout/ propagator/
            (registry,        (generators)         (discovery, updates)
             profiler)
                    │
                    ▼
        ~/.claude/harness-registry/
        (profiles, snapshots, metrics, update-queue)
```

---

## Configuration

```bash
cp .env.example .env
```

| Variable | Required | Description |
|---|---|---|
| `HARNESS_REGISTRY_DIR` | No | Registry location (default: `~/.claude/harness-registry`) |
| `ANTHROPIC_API_KEY` | Cloud/CI only | Used by generated GitHub Actions workflows |
| `GITHUB_TOKEN` | Cloud/CI only | Used by cloud task generators |
| `CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS` | No | Enable Agent Teams on supported plans |

---

## Running tests

```bash
sh tests/run-all.sh        # Run all 20 test suites (Phases 1–11)
sh tests/test-profiler.sh  # Individual suite
```

The test suite is pure shell — no test framework required.

---

## Documentation

- [CLAUDE.md](CLAUDE.md) — Commands, architecture, and key files for Claude Code
- [SKILL.md](SKILL.md) — Skill definition and complete command routing table
- [PROGRESS.md](PROGRESS.md) — Phase-by-phase build log with all deliverables
- [docs/PART1-architecture.md](docs/PART1-architecture.md) — Full architecture design (Korean)
- [docs/PART2-components.md](docs/PART2-components.md) — Component specifications (Korean)
- [docs/PART3-implementation.md](docs/PART3-implementation.md) — Implementation guide (Korean)

---

## Using with Claude Code

This project includes a `CLAUDE.md` that gives Claude Code full context about the codebase.

```bash
claude    # Open Claude Code in this directory — reads CLAUDE.md automatically
```

To activate `/harness` commands globally across all your projects:

```bash
mkdir -p ~/.claude/skills
ln -s "$(pwd)/SKILL.md" ~/.claude/skills/cc-harness.md
```

---

## License

MIT — see [LICENSE](LICENSE)

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md)
