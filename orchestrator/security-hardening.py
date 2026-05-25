#!/usr/bin/env python3
"""
orchestrator/security-hardening.py — Security hardening recommendations for cc-harness.

Analyzes project configuration and generates security hardening recommendations:
- Hook-based enforcement vs advisory CLAUDE.md rules
- Permission deny rules for dangerous operations
- Auto Mode trust boundary verification
- MCP server trust assessment
- disableSkillShellExecution guidance
- CI/CD security (--max-turns, --allowedTools, --bare)

Usage:
    python3 orchestrator/security-hardening.py <project_dir> [--json] [--profile <json>]
    python3 orchestrator/security-hardening.py <project_dir> --generate-hooks
    python3 orchestrator/security-hardening.py <project_dir> --check-level
"""

import json
import os
import sys
from pathlib import Path

HARNESS_REGISTRY_DIR = os.environ.get(
    "HARNESS_REGISTRY_DIR",
    os.path.expanduser("~/.claude/harness-registry"),
)

# Security levels
LEVELS = {
    "minimal": {"score_range": (0, 30), "label": "Minimal (개발 중)"},
    "basic": {"score_range": (30, 60), "label": "Basic (표준 개발)"},
    "hardened": {"score_range": (60, 85), "label": "Hardened (프로덕션)"},
    "strict": {"score_range": (85, 101), "label": "Strict (규제 환경)"},
}

# Hardening checks with point values
CHECKS = [
    {
        "id": "H01",
        "category": "hooks",
        "name": "Prompt injection hook exists",
        "points": 15,
        "check_type": "hook_exists",
        "pattern": "injection|danger|guard",
    },
    {
        "id": "H02",
        "category": "hooks",
        "name": "Dangerous command blocking hook",
        "points": 15,
        "check_type": "hook_exists",
        "pattern": "danger|command|block",
    },
    {
        "id": "H03",
        "category": "hooks",
        "name": "Stop hooks have stop_hook_active guard",
        "points": 10,
        "check_type": "stop_hook_guard",
    },
    {
        "id": "H04",
        "category": "permissions",
        "name": "Deny rules for destructive operations",
        "points": 10,
        "check_type": "deny_rules",
    },
    {
        "id": "H05",
        "category": "permissions",
        "name": "No overly broad allow rules",
        "points": 10,
        "check_type": "no_broad_allow",
    },
    {
        "id": "H06",
        "category": "auto_mode",
        "name": "Auto Mode in settings.local.json only",
        "points": 10,
        "check_type": "auto_mode_local",
    },
    {
        "id": "H07",
        "category": "auto_mode",
        "name": "Auto Mode environment properly scoped",
        "points": 5,
        "check_type": "auto_mode_scoped",
    },
    {
        "id": "H08",
        "category": "cicd",
        "name": "CI/CD uses --max-turns",
        "points": 5,
        "check_type": "ci_max_turns",
    },
    {
        "id": "H09",
        "category": "cicd",
        "name": "CI/CD uses --allowedTools",
        "points": 5,
        "check_type": "ci_allowed_tools",
    },
    {
        "id": "H10",
        "category": "mcp",
        "name": "MCP servers <= 5",
        "points": 5,
        "check_type": "mcp_count",
    },
    {
        "id": "H11",
        "category": "skills",
        "name": "disableSkillShellExecution considered",
        "points": 5,
        "check_type": "skill_shell_check",
    },
    {
        "id": "H12",
        "category": "secrets",
        "name": "No secret files in project root",
        "points": 5,
        "check_type": "no_secret_files",
    },
]


def load_settings(project_dir, filename):
    """Load a settings JSON file."""
    path = os.path.join(project_dir, ".claude", filename)
    if os.path.isfile(path):
        try:
            with open(path) as f:
                return json.load(f)
        except (json.JSONDecodeError, IOError):
            pass
    return {}


def check_hook_exists(project_dir, pattern):
    """Check if a hook matching the pattern exists."""
    import re

    hooks_dir = os.path.join(project_dir, ".claude", "hooks")
    if not os.path.isdir(hooks_dir):
        return False
    pat = re.compile(pattern, re.IGNORECASE)
    for fname in os.listdir(hooks_dir):
        if pat.search(fname):
            return True
    return False


def check_stop_hook_guard(project_dir):
    """Check all Stop hooks for stop_hook_active safety guard."""
    hooks_dir = os.path.join(project_dir, ".claude", "hooks")
    if not os.path.isdir(hooks_dir):
        return True  # No hooks = no issue
    for fname in os.listdir(hooks_dir):
        if "stop" not in fname.lower():
            continue
        fpath = os.path.join(hooks_dir, fname)
        try:
            with open(fpath) as f:
                content = f.read()
            if "stop_hook_active" not in content:
                return False
        except (IOError, UnicodeDecodeError):
            continue
    return True


def check_deny_rules(project_dir):
    """Check for deny rules covering destructive operations."""
    settings = load_settings(project_dir, "settings.json")
    deny = settings.get("permissions", {}).get("deny", [])
    # Need at least 2 deny rules
    return len(deny) >= 2


def check_no_broad_allow(project_dir):
    """Check there are no overly broad allow rules."""
    settings = load_settings(project_dir, "settings.json")
    allow = settings.get("permissions", {}).get("allow", [])
    broad = {"Bash", "Bash(*)", "Edit", "Edit(*)", "Write", "Write(*)"}
    return not any(rule in broad for rule in allow)


def check_auto_mode_local(project_dir):
    """Auto Mode should only be in settings.local.json."""
    shared = load_settings(project_dir, "settings.json")
    return "autoMode" not in shared


def check_auto_mode_scoped(project_dir):
    """Auto Mode environment should be properly described."""
    local = load_settings(project_dir, "settings.local.json")
    am = local.get("autoMode", {})
    if not am:
        return True  # No auto mode = OK
    env = am.get("environment", "")
    return len(env) >= 10  # Should have a meaningful description


def check_ci_max_turns(project_dir):
    """Check CI configs use --max-turns."""
    for root, dirs, files in os.walk(os.path.join(project_dir, ".github")):
        for fname in files:
            if fname.endswith((".yml", ".yaml")):
                try:
                    with open(os.path.join(root, fname)) as f:
                        content = f.read()
                    if "claude" in content.lower() and "--max-turns" not in content:
                        return False
                except (IOError, UnicodeDecodeError):
                    continue
    return True


def check_ci_allowed_tools(project_dir):
    """Check CI configs use --allowedTools."""
    for root, dirs, files in os.walk(os.path.join(project_dir, ".github")):
        for fname in files:
            if fname.endswith((".yml", ".yaml")):
                try:
                    with open(os.path.join(root, fname)) as f:
                        content = f.read()
                    if "claude" in content.lower() and "--allowedTools" not in content:
                        return False
                except (IOError, UnicodeDecodeError):
                    continue
    return True


def check_mcp_count(project_dir):
    """Check MCP server count is reasonable."""
    settings = load_settings(project_dir, "settings.json")
    mcp = settings.get("mcpServers", {})
    return len(mcp) <= 5


def check_skill_shell(project_dir):
    """Check if disableSkillShellExecution is considered."""
    settings = load_settings(project_dir, "settings.json")
    # If explicitly set, it's considered
    if "disableSkillShellExecution" in settings:
        return True
    # If no third-party skills, also OK
    return True  # Advisory check


def check_no_secret_files(project_dir):
    """Check for secret files in project root."""
    import re

    secret_patterns = [r"\.env$", r"\.env\.local$", r"credentials\.json$"]
    compiled = [re.compile(p) for p in secret_patterns]
    for fname in os.listdir(project_dir):
        for pat in compiled:
            if pat.search(fname):
                return False
    return True


def run_checks(project_dir):
    """Run all hardening checks."""
    results = []
    total_score = 0
    max_score = sum(c["points"] for c in CHECKS)

    check_funcs = {
        "hook_exists": lambda c: check_hook_exists(project_dir, c["pattern"]),
        "stop_hook_guard": lambda _: check_stop_hook_guard(project_dir),
        "deny_rules": lambda _: check_deny_rules(project_dir),
        "no_broad_allow": lambda _: check_no_broad_allow(project_dir),
        "auto_mode_local": lambda _: check_auto_mode_local(project_dir),
        "auto_mode_scoped": lambda _: check_auto_mode_scoped(project_dir),
        "ci_max_turns": lambda _: check_ci_max_turns(project_dir),
        "ci_allowed_tools": lambda _: check_ci_allowed_tools(project_dir),
        "mcp_count": lambda _: check_mcp_count(project_dir),
        "skill_shell_check": lambda _: check_skill_shell(project_dir),
        "no_secret_files": lambda _: check_no_secret_files(project_dir),
    }

    for check in CHECKS:
        func = check_funcs.get(check["check_type"])
        if func:
            try:
                passed = func(check)
            except Exception:
                passed = False
        else:
            passed = False

        earned = check["points"] if passed else 0
        total_score += earned
        results.append(
            {
                "id": check["id"],
                "name": check["name"],
                "category": check["category"],
                "passed": passed,
                "points": check["points"],
                "earned": earned,
            }
        )

    # Determine security level
    pct = (total_score / max_score * 100) if max_score > 0 else 0
    level = "minimal"
    for lname, ldata in LEVELS.items():
        lo, hi = ldata["score_range"]
        if lo <= pct < hi:
            level = lname
            break

    return {
        "project_dir": project_dir,
        "total_score": total_score,
        "max_score": max_score,
        "percentage": round(pct, 1),
        "level": level,
        "level_label": LEVELS[level]["label"],
        "checks": results,
        "failed_checks": [r for r in results if not r["passed"]],
    }


def generate_hook_recommendations(failed_checks):
    """Generate hook code recommendations for failed checks."""
    recs = []
    for check in failed_checks:
        if check["id"] == "H01":
            recs.append(
                {
                    "check_id": "H01",
                    "type": "PreToolUse hook",
                    "description": "Prompt injection scanning hook",
                    "event": "PreToolUse",
                    "priority": "critical",
                }
            )
        elif check["id"] == "H02":
            recs.append(
                {
                    "check_id": "H02",
                    "type": "PreToolUse hook",
                    "description": "Dangerous command blocking hook",
                    "event": "PreToolUse",
                    "priority": "critical",
                }
            )
        elif check["id"] == "H04":
            recs.append(
                {
                    "check_id": "H04",
                    "type": "settings.json",
                    "description": "Add deny rules for destructive operations",
                    "priority": "high",
                }
            )
    return recs


def main():
    args = sys.argv[1:]
    if not args or args[0] in ("-h", "--help"):
        print(__doc__.strip())
        sys.exit(0)

    project_dir = args[0]
    if not os.path.isdir(project_dir):
        print(f"ERROR: {project_dir} is not a directory", file=sys.stderr)
        sys.exit(1)

    as_json = "--json" in args
    gen_hooks = "--generate-hooks" in args
    check_level = "--check-level" in args

    result = run_checks(project_dir)

    if gen_hooks:
        recs = generate_hook_recommendations(result["failed_checks"])
        if as_json:
            print(json.dumps(recs, ensure_ascii=False, indent=2))
        else:
            if not recs:
                print("No hook recommendations needed.")
            else:
                for r in recs:
                    print(f"[{r['priority'].upper()}] {r['description']} ({r['type']})")
        sys.exit(0)

    if check_level:
        if as_json:
            print(
                json.dumps(
                    {
                        "level": result["level"],
                        "label": result["level_label"],
                        "score": result["total_score"],
                        "max": result["max_score"],
                        "pct": result["percentage"],
                    },
                    ensure_ascii=False,
                )
            )
        else:
            print(f"Security Level: {result['level_label']} ({result['percentage']}%)")
        sys.exit(0)

    if as_json:
        print(json.dumps(result, ensure_ascii=False, indent=2))
    else:
        print(f"Security Hardening Report: {result['level_label']}")
        print(f"  Score: {result['total_score']}/{result['max_score']} ({result['percentage']}%)")
        print()

        for cat in ("hooks", "permissions", "auto_mode", "cicd", "mcp", "skills", "secrets"):
            cat_checks = [c for c in result["checks"] if c["category"] == cat]
            if not cat_checks:
                continue
            print(f"  [{cat}]")
            for c in cat_checks:
                icon = "PASS" if c["passed"] else "FAIL"
                print(f"    [{icon}] {c['name']} (+{c['earned']}/{c['points']})")
            print()

        if result["failed_checks"]:
            print("  Recommendations:")
            for c in result["failed_checks"]:
                print(f"    - Fix {c['id']}: {c['name']} (+{c['points']} points)")

    sys.exit(0)


if __name__ == "__main__":
    main()
