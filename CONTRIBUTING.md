# Contributing to cc-harness

Thank you for your interest in contributing. cc-harness is a Claude Code skill written in POSIX
shell and Python 3. Contributions of all sizes are welcome — bug fixes, new project-type profiles,
scout sources, generator improvements, and documentation.

---

## Development setup

```bash
git clone https://github.com/bini5753/cc-harness.git
cd cc-harness
./setup.sh
```

Prerequisites: `jq`, `python3` 3.8+, and Claude Code (for manual testing of `/harness` commands).

---

## Project structure

```
core/          Registry + profiler utilities — these are the most load-bearing files
bootstrapper/  Generator prompts — Markdown files that Claude Code executes
commands/      /harness subcommand definitions — one .md file per subcommand
profiles/      JSON templates — base profile + 6 project-type defaults
checker/       Preflight validation scripts
scout/         Source scanning + evaluation
propagator/    Cross-project update engine
tests/         Shell test suites (one file per Phase)
```

See [CLAUDE.md](CLAUDE.md) for the full directory breakdown and key file list.

---

## Running tests

```bash
sh tests/run-all.sh          # Full suite (Phases 1–11, ~20 suites)
sh tests/test-profiler.sh    # Individual suite
sh tests/test-checker.sh
```

The test suite is pure POSIX shell. No framework to install. All suites must pass before a PR
is considered ready for merge.

---

## Branch and PR workflow

1. Fork the repo and create a branch from `main`:
   ```bash
   git checkout -b feat/your-feature
   ```

2. Make your changes. If adding a new generator or subcommand, follow the existing pattern —
   look at `bootstrapper/generate-hooks.md` or `commands/harness-audit.md` as reference.

3. Add or update tests. Every substantive change to a shell script or Python module should
   have a corresponding test case in `tests/test-<module>.sh`.

4. Run the full test suite:
   ```bash
   sh tests/run-all.sh
   ```

5. Open a pull request against `main`. Fill in the pull request template.

---

## Code style

**Shell scripts**
- POSIX `sh` compatible — no bash-isms unless the file is explicitly `#!/usr/bin/env bash`
- `set -e` at top of every standalone script
- Prefix private variables with `_` to avoid polluting sourced environments
- All error output goes to stderr (`>&2`)
- Functions are named with `module_verb` convention (e.g. `registry_init`, `profiler_scan_signatures`)

**Python scripts**
- Python 3.8+ standard library only — no third-party packages
- Type hints for all function signatures
- `argparse` for CLI argument handling
- Exit codes: 0 = success, 1 = error, 2 = usage error (mirrors shell conventions)

**Markdown prompt files** (bootstrapper/, commands/)
- YAML front matter: `name` and `description` fields
- Korean language is used in internal command prompts for historical reasons and is intentional
- New commands added to `commands/` must also be registered in `SKILL.md`'s routing table

**JSON files** (profiles/)
- 2-space indentation
- Include a `"_comment"` or `"description"` field at the top level

---

## Adding a new project-type profile

1. Add a new entry to `core/project-types.json` with `id`, `name`, `file_signatures`, and `keywords`.
2. Create `profiles/defaults/<type-id>.json` inheriting from `base.json` (use `"extends": "base"`).
3. Add tests to `tests/test-profiler.sh` that verify detection and template resolution.
4. Update the profiles table in `CLAUDE.md` if the type is user-visible.

## Adding a scout source

1. Add an entry to `scout/sources.json` with `id`, `type`, `check_method`, `languages`, and `signals`.
2. Update `scout/scan.sh` to handle the new `check_method`.
3. Add test cases to `tests/test-scout.sh`.

---

## Security

- Never commit secrets, API keys, or personal access tokens.
- The `.gitignore` blocks `.env` — keep it that way.
- If you find a security issue, please open a private GitHub Security Advisory rather than a
  public issue.

---

## Using Claude Code to contribute

This project includes `CLAUDE.md` and `SKILL.md`. If you use Claude Code for development:

```bash
claude    # Opens Claude Code with full harness context loaded
```

The `/harness audit` command will identify gaps in any new component you add. The test suite
doubles as a spec — write tests first when adding new shell utilities.

---

## Commit message format

```
<type>: <description>
```

Types: `feat`, `fix`, `refactor`, `docs`, `test`, `chore`

Examples:
```
feat: add rust project type to profiler
fix: handle missing registry on first propagate run
test: add coverage for snapshot restore edge cases
```

---

## Questions?

Open a GitHub Discussion or file an issue using the bug report template.
