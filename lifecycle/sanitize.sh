#!/bin/sh
# lifecycle/sanitize.sh — Export data sanitizer for cc-harness
# Strips sensitive data (API keys, tokens, paths, credentials) from export bundles.
#
# Usage:
#   sh lifecycle/sanitize.sh <export_json> [--output <path>] [--json] [--dry-run]
#   sh lifecycle/sanitize.sh <export_json> --check
#   cat export.json | sh lifecycle/sanitize.sh --stdin [--output <path>]
#
# Exit codes:
#   0 = Success (sanitized or clean)
#   1 = Error
#   2 = Sensitive data found (with --check)

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

usage() {
    echo "Usage: sh lifecycle/sanitize.sh <export_json> [options]" >&2
    echo "옵션: --output <path> | --json | --dry-run | --check | --stdin" >&2
    exit 1
}

# Check jq
if ! command -v jq >/dev/null 2>&1; then
    echo "ERROR: jq is required but not installed." >&2
    exit 1
fi

# --- Sensitive pattern definitions ---

# Python script for sanitization (handles complex JSON traversal)
sanitize_json() {
    _input_file="$1"
    _dry_run="$2"

    python3 - "$_input_file" "$_dry_run" <<'PYEOF'
import json
import re
import sys
import os

input_file = sys.argv[1]
dry_run = sys.argv[2] == "true"

# Patterns to redact
SECRET_PATTERNS = [
    (re.compile(r'(sk-[a-zA-Z0-9]{20,})'), '[REDACTED_API_KEY]'),
    (re.compile(r'(AKIA[0-9A-Z]{16})'), '[REDACTED_AWS_KEY]'),
    (re.compile(r'(ghp_[a-zA-Z0-9]{36})'), '[REDACTED_GITHUB_TOKEN]'),
    (re.compile(r'(gho_[a-zA-Z0-9]{36})'), '[REDACTED_GITHUB_OAUTH]'),
    (re.compile(r'(xox[bpsa]-[a-zA-Z0-9\-]+)'), '[REDACTED_SLACK_TOKEN]'),
    (re.compile(r'(eyJ[a-zA-Z0-9_-]{20,}\.[a-zA-Z0-9_-]{20,}\.[a-zA-Z0-9_-]{20,})'), '[REDACTED_JWT]'),
    (re.compile(r'(?i)(api[_-]?key|secret[_-]?key|access[_-]?token|auth[_-]?token)\s*[:=]\s*["\']([^"\']{8,})["\']'),
     lambda m: f'{m.group(1)}="[REDACTED]"'),
    (re.compile(r'(?i)(password)\s*[:=]\s*["\']([^"\']{4,})["\']'),
     lambda m: f'{m.group(1)}="[REDACTED]"'),
]

# Keys to redact entirely
SENSITIVE_KEYS = {
    'api_key', 'apiKey', 'secret_key', 'secretKey',
    'access_token', 'accessToken', 'auth_token', 'authToken',
    'password', 'credential', 'private_key', 'privateKey',
    'webhook_secret', 'webhookSecret', 'signing_secret',
}

# Path patterns to anonymize
HOME = os.path.expanduser('~')
USERNAME = os.path.basename(HOME)

findings = []

def sanitize_value(value, key_path=""):
    """Recursively sanitize a JSON value."""
    if isinstance(value, dict):
        result = {}
        for k, v in value.items():
            new_path = f"{key_path}.{k}" if key_path else k
            if k.lower() in {s.lower() for s in SENSITIVE_KEYS}:
                if v and isinstance(v, str) and len(v) > 0:
                    findings.append({
                        "type": "sensitive_key",
                        "path": new_path,
                        "key": k,
                    })
                    result[k] = "[REDACTED]"
                else:
                    result[k] = v
            else:
                result[k] = sanitize_value(v, new_path)
        return result
    elif isinstance(value, list):
        return [sanitize_value(item, f"{key_path}[{i}]") for i, item in enumerate(value)]
    elif isinstance(value, str):
        sanitized = value
        # Redact secrets
        for pattern, replacement in SECRET_PATTERNS:
            if callable(replacement):
                new_val = pattern.sub(replacement, sanitized)
            else:
                new_val = pattern.sub(replacement, sanitized)
            if new_val != sanitized:
                findings.append({
                    "type": "secret_pattern",
                    "path": key_path,
                    "pattern": pattern.pattern[:50],
                })
                sanitized = new_val
        # Anonymize home directory paths
        if HOME in sanitized:
            findings.append({
                "type": "path_exposure",
                "path": key_path,
            })
            sanitized = sanitized.replace(HOME, "/home/user")
        elif USERNAME in sanitized and len(USERNAME) > 2:
            sanitized = sanitized.replace(f"/Users/{USERNAME}", "/home/user")
            sanitized = sanitized.replace(f"/home/{USERNAME}", "/home/user")
        # Also anonymize any /Users/<username>/ or /home/<username>/ pattern
        user_path_pat = re.compile(r'/(Users|home)/([a-zA-Z0-9._-]+)')
        m = user_path_pat.search(sanitized)
        if m and m.group(2) not in ('user', 'shared', 'lib', 'local', 'bin'):
            findings.append({
                "type": "path_exposure",
                "path": key_path,
            })
            sanitized = user_path_pat.sub(r'/home/user', sanitized)
        return sanitized
    else:
        return value


with open(input_file) as f:
    data = json.load(f)

sanitized = sanitize_value(data)

result = {
    "sanitized": sanitized,
    "findings_count": len(findings),
    "findings": findings,
    "dry_run": dry_run,
}

json.dump(result, sys.stdout, ensure_ascii=False, indent=2)
PYEOF
}

# --- Parse arguments ---

INPUT_FILE=""
OUTPUT_FILE=""
AS_JSON=false
DRY_RUN=false
CHECK_ONLY=false
USE_STDIN=false

while [ $# -gt 0 ]; do
    case "$1" in
        --output) OUTPUT_FILE="$2"; shift 2 ;;
        --json) AS_JSON=true; shift ;;
        --dry-run) DRY_RUN=true; shift ;;
        --check) CHECK_ONLY=true; shift ;;
        --stdin) USE_STDIN=true; shift ;;
        -h|--help) usage ;;
        *)
            if [ -z "$INPUT_FILE" ]; then
                INPUT_FILE="$1"
            fi
            shift
            ;;
    esac
done

# Handle stdin mode
if $USE_STDIN; then
    INPUT_FILE="$(mktemp).json"
    cat > "$INPUT_FILE"
    trap 'rm -f "$INPUT_FILE"' EXIT
elif [ -z "$INPUT_FILE" ]; then
    usage
fi

if [ ! -f "$INPUT_FILE" ]; then
    echo "ERROR: File not found: $INPUT_FILE" >&2
    exit 1
fi

# Validate JSON
if ! jq empty "$INPUT_FILE" 2>/dev/null; then
    echo "ERROR: Invalid JSON: $INPUT_FILE" >&2
    exit 1
fi

# Run sanitization
_result="$(sanitize_json "$INPUT_FILE" "$DRY_RUN")"
_findings_count="$(printf '%s\n' "$_result" | jq -r '.findings_count')"

if $CHECK_ONLY; then
    if $AS_JSON; then
        printf '%s\n' "$_result" | jq '{findings_count: .findings_count, findings: .findings}'
    else
        if [ "$_findings_count" -gt 0 ] 2>/dev/null; then
            echo "WARNING: $_findings_count sensitive item(s) found in export"
            printf '%s\n' "$_result" | jq -r '.findings[] | "  [\(.type)] \(.path)"'
        else
            echo "No sensitive data detected."
        fi
    fi
    if [ "$_findings_count" -gt 0 ] 2>/dev/null; then
        exit 2
    fi
    exit 0
fi

if $DRY_RUN; then
    if $AS_JSON; then
        printf '%s\n' "$_result" | jq '{dry_run: true, findings_count: .findings_count, findings: .findings}'
    else
        echo "[DRY-RUN] Would sanitize $_findings_count item(s)"
        if [ "$_findings_count" -gt 0 ] 2>/dev/null; then
            printf '%s\n' "$_result" | jq -r '.findings[] | "  [\(.type)] \(.path)"'
        fi
    fi
    exit 0
fi

# Extract sanitized data
_sanitized="$(printf '%s\n' "$_result" | jq '.sanitized')"

if [ -n "$OUTPUT_FILE" ]; then
    printf '%s\n' "$_sanitized" | jq '.' > "$OUTPUT_FILE"
    echo "Sanitized export written to $OUTPUT_FILE ($_findings_count items redacted)"
else
    if $AS_JSON; then
        printf '%s\n' "$_result"
    else
        printf '%s\n' "$_sanitized" | jq '.'
    fi
fi

exit 0
