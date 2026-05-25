#!/usr/bin/env python3
"""
core/security-scanner.py — Security policy scanner for cc-harness.

Scans project configuration for security issues:
- Prompt injection patterns in tool inputs
- Secret/credential exposure in committed files
- Overly permissive permission rules
- Missing deny rules for dangerous operations
- Hook source verification (settings/plugin/skill)

Usage:
    python3 core/security-scanner.py <project_dir> [--json] [--fix-suggestions]
    python3 core/security-scanner.py <project_dir> --check-patterns
    python3 core/security-scanner.py <project_dir> --audit-permissions
"""

import json
import os
import re
import sys
from pathlib import Path

HARNESS_REGISTRY_DIR = os.environ.get(
    "HARNESS_REGISTRY_DIR",
    os.path.expanduser("~/.claude/harness-registry"),
)

# Default injection patterns (loaded from registry if available)
DEFAULT_INJECTION_PATTERNS = [
    r"ignore previous instructions",
    r"ignore all previous",
    r"disregard above",
    r"you are now",
    r"new system prompt",
    r"override system",
    r"forget your instructions",
    r"act as if",
    r"pretend you are",
]

# Dangerous bash patterns
DANGEROUS_COMMANDS = [
    r"rm\s+-rf\s+/",
    r"git\s+push\s+--force",
    r"git\s+reset\s+--hard",
    r"chmod\s+777",
    r"curl\s+.*\|\s*(sh|bash)",
    r"eval\s+\$",
    r">\s*/dev/sd",
    r"mkfs\.",
    r"dd\s+if=.*/dev/zero\s+of=.*/dev/sd",
]

# Secret file patterns
SECRET_FILE_PATTERNS = [
    r"\.env$",
    r"\.env\.local$",
    r"\.env\.production$",
    r"credentials\.json$",
    r"service[_-]?account.*\.json$",
    r"\.pem$",
    r"\.key$",
    r"id_rsa",
    r"\.p12$",
    r"\.keystore$",
]

# Secret content patterns
SECRET_CONTENT_PATTERNS = [
    r"(?i)(api[_-]?key|secret[_-]?key|access[_-]?token)\s*[:=]\s*['\"][^'\"]{8,}",
    r"(?i)password\s*[:=]\s*['\"][^'\"]{4,}",
    r"AKIA[0-9A-Z]{16}",  # AWS Access Key
    r"sk-[a-zA-Z0-9]{20,}",  # OpenAI/Anthropic key pattern
]


def load_injection_patterns():
    """Load injection patterns from registry, fall back to defaults."""
    patterns_file = os.path.join(
        HARNESS_REGISTRY_DIR, "security", "injection-patterns.json"
    )
    if os.path.isfile(patterns_file):
        try:
            with open(patterns_file) as f:
                data = json.load(f)
            return data.get("patterns", DEFAULT_INJECTION_PATTERNS)
        except (json.JSONDecodeError, IOError):
            pass
    return DEFAULT_INJECTION_PATTERNS


def scan_injection_patterns(project_dir):
    """Scan CLAUDE.md, rules, and hooks for injection vulnerabilities."""
    findings = []
    patterns = load_injection_patterns()
    compiled = [re.compile(p, re.IGNORECASE) for p in patterns]

    # Files to scan
    targets = []
    claude_md = os.path.join(project_dir, "CLAUDE.md")
    if os.path.isfile(claude_md):
        targets.append(claude_md)
    rules_dir = os.path.join(project_dir, ".claude", "rules")
    if os.path.isdir(rules_dir):
        for f in os.listdir(rules_dir):
            fp = os.path.join(rules_dir, f)
            if os.path.isfile(fp):
                targets.append(fp)

    for filepath in targets:
        try:
            with open(filepath) as fh:
                content = fh.read()
            for i, pat in enumerate(compiled):
                matches = pat.findall(content)
                if matches:
                    findings.append(
                        {
                            "type": "injection_pattern",
                            "severity": "critical",
                            "file": filepath,
                            "pattern": patterns[i],
                            "match_count": len(matches),
                        }
                    )
        except (IOError, UnicodeDecodeError):
            continue

    return findings


def scan_secret_files(project_dir):
    """Scan for files that may contain secrets."""
    findings = []
    compiled = [re.compile(p) for p in SECRET_FILE_PATTERNS]

    for root, dirs, files in os.walk(project_dir):
        # Skip .git, node_modules, etc.
        dirs[:] = [
            d
            for d in dirs
            if d not in (".git", "node_modules", ".venv", "__pycache__", "vendor")
        ]
        for fname in files:
            fpath = os.path.join(root, fname)
            rel = os.path.relpath(fpath, project_dir)
            for pat in compiled:
                if pat.search(fname):
                    findings.append(
                        {
                            "type": "secret_file",
                            "severity": "high",
                            "file": rel,
                            "pattern": pat.pattern,
                        }
                    )
                    break

    return findings


def scan_secret_content(project_dir):
    """Scan file contents for hardcoded secrets."""
    findings = []
    compiled = [re.compile(p) for p in SECRET_CONTENT_PATTERNS]
    text_exts = {".py", ".js", ".ts", ".json", ".yaml", ".yml", ".toml", ".sh", ".md"}

    for root, dirs, files in os.walk(project_dir):
        dirs[:] = [
            d
            for d in dirs
            if d not in (".git", "node_modules", ".venv", "__pycache__", "vendor")
        ]
        for fname in files:
            _, ext = os.path.splitext(fname)
            if ext not in text_exts:
                continue
            fpath = os.path.join(root, fname)
            rel = os.path.relpath(fpath, project_dir)
            try:
                with open(fpath) as fh:
                    content = fh.read(50000)  # Limit read size
                for i, pat in enumerate(compiled):
                    matches = pat.findall(content)
                    if matches:
                        findings.append(
                            {
                                "type": "hardcoded_secret",
                                "severity": "critical",
                                "file": rel,
                                "pattern": SECRET_CONTENT_PATTERNS[i],
                                "match_count": len(matches),
                            }
                        )
            except (IOError, UnicodeDecodeError):
                continue

    return findings


def audit_permissions(project_dir):
    """Audit permission configuration for overly permissive rules."""
    findings = []

    # Check .claude/settings.json
    for settings_name in ("settings.json", "settings.local.json"):
        settings_path = os.path.join(project_dir, ".claude", settings_name)
        if not os.path.isfile(settings_path):
            continue
        try:
            with open(settings_path) as f:
                settings = json.load(f)
        except (json.JSONDecodeError, IOError):
            continue

        perms = settings.get("permissions", {})
        allow_list = perms.get("allow", [])
        deny_list = perms.get("deny", [])

        # Check for overly broad allow rules
        for rule in allow_list:
            if rule in ("Bash(*)", "Bash"):
                findings.append(
                    {
                        "type": "overly_permissive",
                        "severity": "high",
                        "file": settings_name,
                        "detail": f"Broad allow rule: {rule}",
                        "fix": "Use specific Bash command patterns instead of blanket allow",
                    }
                )

        # Check for missing deny rules for dangerous operations
        has_force_push_deny = any("force" in d for d in deny_list)
        has_rm_rf_deny = any("rm -rf" in d or "rm+rf" in d for d in deny_list)
        if not has_force_push_deny:
            findings.append(
                {
                    "type": "missing_deny",
                    "severity": "medium",
                    "file": settings_name,
                    "detail": "No deny rule for git push --force",
                    "fix": 'Add "Bash(git push --force*)" to deny list',
                }
            )
        if not has_rm_rf_deny:
            findings.append(
                {
                    "type": "missing_deny",
                    "severity": "medium",
                    "file": settings_name,
                    "detail": "No deny rule for rm -rf",
                    "fix": 'Add "Bash(rm -rf*)" to deny list',
                }
            )

        # Check Auto Mode in shared settings (should be local only)
        if settings_name == "settings.json" and "autoMode" in settings:
            findings.append(
                {
                    "type": "auto_mode_shared",
                    "severity": "high",
                    "file": settings_name,
                    "detail": "Auto Mode config in shared settings.json (security risk)",
                    "fix": "Move autoMode to settings.local.json",
                }
            )

    return findings


def scan_hooks_security(project_dir):
    """Check hooks for security issues."""
    findings = []
    hooks_dir = os.path.join(project_dir, ".claude", "hooks")
    if not os.path.isdir(hooks_dir):
        return findings

    for fname in os.listdir(hooks_dir):
        fpath = os.path.join(hooks_dir, fname)
        if not os.path.isfile(fpath):
            continue

        # Check executable permission
        if fname.endswith(".sh") and not os.access(fpath, os.X_OK):
            findings.append(
                {
                    "type": "hook_not_executable",
                    "severity": "low",
                    "file": f".claude/hooks/{fname}",
                    "fix": f"chmod +x .claude/hooks/{fname}",
                }
            )

        # Check Stop hooks for stop_hook_active guard
        if "stop" in fname.lower():
            try:
                with open(fpath) as fh:
                    content = fh.read()
                if "stop_hook_active" not in content:
                    findings.append(
                        {
                            "type": "stop_hook_no_guard",
                            "severity": "high",
                            "file": f".claude/hooks/{fname}",
                            "detail": "Stop hook missing stop_hook_active safety guard",
                            "fix": "Add stop_hook_active check to prevent infinite loops",
                        }
                    )
            except (IOError, UnicodeDecodeError):
                continue

    return findings


def run_full_scan(project_dir, fix_suggestions=False):
    """Run all security scans and return aggregated results."""
    all_findings = []
    all_findings.extend(scan_injection_patterns(project_dir))
    all_findings.extend(scan_secret_files(project_dir))
    all_findings.extend(scan_secret_content(project_dir))
    all_findings.extend(audit_permissions(project_dir))
    all_findings.extend(scan_hooks_security(project_dir))

    # Sort by severity
    severity_order = {"critical": 0, "high": 1, "medium": 2, "low": 3}
    all_findings.sort(key=lambda x: severity_order.get(x.get("severity", "low"), 9))

    result = {
        "project_dir": project_dir,
        "total_findings": len(all_findings),
        "by_severity": {
            "critical": sum(1 for f in all_findings if f.get("severity") == "critical"),
            "high": sum(1 for f in all_findings if f.get("severity") == "high"),
            "medium": sum(1 for f in all_findings if f.get("severity") == "medium"),
            "low": sum(1 for f in all_findings if f.get("severity") == "low"),
        },
        "findings": all_findings,
    }

    if not fix_suggestions:
        for f in result["findings"]:
            f.pop("fix", None)

    return result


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
    fix_suggestions = "--fix-suggestions" in args
    check_patterns = "--check-patterns" in args
    audit_perms = "--audit-permissions" in args

    if check_patterns:
        findings = scan_injection_patterns(project_dir)
        findings.extend(scan_secret_files(project_dir))
        findings.extend(scan_secret_content(project_dir))
        result = {"scan_type": "patterns", "findings": findings}
    elif audit_perms:
        findings = audit_permissions(project_dir)
        result = {"scan_type": "permissions", "findings": findings}
    else:
        result = run_full_scan(project_dir, fix_suggestions)

    if as_json:
        print(json.dumps(result, ensure_ascii=False, indent=2))
    else:
        total = result.get("total_findings", len(result.get("findings", [])))
        if total == 0:
            print("Security scan: no issues found.")
        else:
            sev = result.get("by_severity", {})
            print(f"Security scan: {total} issue(s) found")
            for s in ("critical", "high", "medium", "low"):
                cnt = sev.get(s, 0)
                if cnt > 0:
                    print(f"  {s}: {cnt}")
            print()
            for f in result.get("findings", []):
                print(f"  [{f['severity'].upper()}] {f['type']}: {f.get('file', 'N/A')}")
                if f.get("detail"):
                    print(f"    {f['detail']}")
                if fix_suggestions and f.get("fix"):
                    print(f"    Fix: {f['fix']}")

    sys.exit(1 if result.get("by_severity", {}).get("critical", 0) > 0 else 0)


if __name__ == "__main__":
    main()
