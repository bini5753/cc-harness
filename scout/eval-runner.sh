#!/bin/sh
# scout/eval-runner.sh — Evaluation runner for scout findings
# POSIX-compatible. Sources core/registry.sh.
# Usage: sh scout/eval-runner.sh <project_dir> [--json] [--scan-file <path>] [--auto]
#
# Reads scan results (from scan.sh --json output or a file) and evaluates each finding.
# Produces evaluation scores and recommendations.
#
# Exit codes:
#   0 = evaluation complete
#   1 = error
#   2 = usage error

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

. "$PROJECT_ROOT/core/registry.sh"

# ---------------------------------------------------------------------------
# Arguments
# ---------------------------------------------------------------------------

PROJ_DIR=""
JSON_OUTPUT=0
SCAN_FILE=""
AUTO_MODE=0

for _arg in "$@"; do
    case "$_arg" in
        --json) JSON_OUTPUT=1 ;;
        --auto) AUTO_MODE=1 ;;
        --scan-file) _next_is_file=1 ;;
        -*)
            if [ "${_next_is_file:-}" = "1" ]; then
                SCAN_FILE="$_arg"
                _next_is_file=""
            else
                echo "Unknown flag: $_arg" >&2; exit 2
            fi
            ;;
        *)
            if [ "${_next_is_file:-}" = "1" ]; then
                SCAN_FILE="$_arg"
                _next_is_file=""
            elif [ -z "$PROJ_DIR" ]; then
                PROJ_DIR="$_arg"
            fi
            ;;
    esac
done

if [ -z "$PROJ_DIR" ]; then
    echo "Usage: eval-runner.sh <project_dir> [--json] [--scan-file <path>] [--auto]" >&2
    exit 2
fi

PROJ_DIR="$(cd "$PROJ_DIR" && pwd)"

# ---------------------------------------------------------------------------
# Get scan results
# ---------------------------------------------------------------------------

if [ -n "$SCAN_FILE" ] && [ -f "$SCAN_FILE" ]; then
    SCAN_JSON=$(cat "$SCAN_FILE")
else
    # Run scan to get findings
    SCAN_JSON=$(sh "$SCRIPT_DIR/scan.sh" "$PROJ_DIR" --json 2>/dev/null || echo '{"findings":[],"finding_count":0}')
fi

# ---------------------------------------------------------------------------
# Get pattern analysis
# ---------------------------------------------------------------------------

PATTERN_JSON=$(python3 "$SCRIPT_DIR/pattern-detector.py" "$PROJ_DIR" --json 2>/dev/null || echo '{"patterns":[],"pattern_count":0}')

# ---------------------------------------------------------------------------
# Evaluate findings
# ---------------------------------------------------------------------------

EVAL_RESULTS=$(python3 -c "
import json
import sys

scan_data = json.loads('''$SCAN_JSON''')
pattern_data = json.loads('''$PATTERN_JSON''')

findings = scan_data.get('findings', [])
patterns = pattern_data.get('patterns', [])
language = scan_data.get('language', pattern_data.get('language', 'unknown'))

evaluations = []

# Score findings from scan
for f in findings:
    source = f.get('source', '')
    severity = f.get('severity', 'info')
    title = f.get('title', '')

    # Heuristic scoring based on type and severity
    severity_scores = {'high': 9, 'medium': 7, 'low': 4, 'info': 2}
    base_value = severity_scores.get(severity, 2)

    scores = {
        'compatibility': 8,  # Already detected in project
        'value': base_value,
        'cost': 8,  # Most scan findings are low-cost actions
        'risk': 7 if severity != 'high' else 5,
        'maturity': 8,
    }

    # Adjust by source type
    if 'security' in f.get('type', ''):
        scores['value'] = 10
        scores['risk'] = 4
    elif 'outdated' in f.get('type', ''):
        scores['value'] = 6
    elif 'suggestion' in f.get('type', ''):
        scores['value'] = 5

    # Weighted score
    weighted = (
        scores['compatibility'] * 0.25 +
        scores['value'] * 0.30 +
        scores['cost'] * 0.15 +
        scores['risk'] * 0.15 +
        scores['maturity'] * 0.15
    )

    if weighted >= 8.0:
        grade = 'strongly_recommended'
    elif weighted >= 6.0:
        grade = 'recommended'
    elif weighted >= 4.0:
        grade = 'notable'
    else:
        grade = 'not_recommended'

    evaluations.append({
        'source': 'scan',
        'finding_id': f.get('id', 0),
        'title': title,
        'detail': f.get('detail', ''),
        'severity': severity,
        'scores': scores,
        'weighted_score': round(weighted, 1),
        'grade': grade,
        'skill_creator_eligible': weighted >= 6.0,
    })

# Score patterns from pattern-detector
for p in patterns:
    severity = p.get('severity', 'info')
    severity_scores = {'high': 9, 'medium': 7, 'low': 5, 'info': 3}
    base_value = severity_scores.get(severity, 3)

    for rec in p.get('recommendations', []):
        scores = {
            'compatibility': 8,
            'value': base_value,
            'cost': 7,
            'risk': 8,
            'maturity': 7,
        }

        rec_type = rec.get('type', '')
        if rec_type == 'security':
            scores['value'] = 9
        elif rec_type == 'mcp':
            scores['cost'] = 6  # MCP adds context overhead
        elif rec_type == 'workflow':
            scores['value'] = base_value + 1

        weighted = (
            scores['compatibility'] * 0.25 +
            scores['value'] * 0.30 +
            scores['cost'] * 0.15 +
            scores['risk'] * 0.15 +
            scores['maturity'] * 0.15
        )

        if weighted >= 8.0:
            grade = 'strongly_recommended'
        elif weighted >= 6.0:
            grade = 'recommended'
        elif weighted >= 4.0:
            grade = 'notable'
        else:
            grade = 'not_recommended'

        evaluations.append({
            'source': 'pattern',
            'pattern_id': p.get('id', ''),
            'title': f\"{p['name']}: {rec['id']}\",
            'detail': rec.get('reason', ''),
            'severity': severity,
            'scores': scores,
            'weighted_score': round(weighted, 1),
            'grade': grade,
            'skill_creator_eligible': weighted >= 6.0 and rec_type in ('tool', 'mcp', 'workflow'),
        })

# Sort by weighted score descending
evaluations.sort(key=lambda x: x['weighted_score'], reverse=True)

result = {
    'project_dir': '$PROJ_DIR',
    'language': language,
    'total_evaluations': len(evaluations),
    'strongly_recommended': sum(1 for e in evaluations if e['grade'] == 'strongly_recommended'),
    'recommended': sum(1 for e in evaluations if e['grade'] == 'recommended'),
    'notable': sum(1 for e in evaluations if e['grade'] == 'notable'),
    'not_recommended': sum(1 for e in evaluations if e['grade'] == 'not_recommended'),
    'skill_creator_eligible': sum(1 for e in evaluations if e.get('skill_creator_eligible')),
    'evaluations': evaluations,
}

print(json.dumps(result, ensure_ascii=False))
" 2>/dev/null || echo '{"total_evaluations":0,"evaluations":[]}')

# ---------------------------------------------------------------------------
# Save evaluation history
# ---------------------------------------------------------------------------

if registry_exists 2>/dev/null; then
    _hist_dir="$HARNESS_REGISTRY_DIR/scout-history"
    mkdir -p "$_hist_dir"
    _ts="$(_utc_timestamp)"
    _total=$(echo "$EVAL_RESULTS" | python3 -c "import sys,json; print(json.load(sys.stdin).get('total_evaluations',0))" 2>/dev/null || echo "0")
    _sr=$(echo "$EVAL_RESULTS" | python3 -c "import sys,json; print(json.load(sys.stdin).get('strongly_recommended',0))" 2>/dev/null || echo "0")
    _hist="{\"timestamp\":\"$_ts\",\"project\":\"$PROJ_DIR\",\"total\":$_total,\"strongly_recommended\":$_sr}"
    printf '%s\n' "$_hist" >> "$_hist_dir/eval-log.jsonl"
fi

# ---------------------------------------------------------------------------
# Output
# ---------------------------------------------------------------------------

if [ "$JSON_OUTPUT" -eq 1 ]; then
    echo "$EVAL_RESULTS" | python3 -c "import sys,json; print(json.dumps(json.load(sys.stdin), ensure_ascii=False, indent=2))"
else
    echo ""
    printf '  Scout 평가 결과\n'
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

    _total=$(echo "$EVAL_RESULTS" | python3 -c "import sys,json; print(json.load(sys.stdin).get('total_evaluations',0))" 2>/dev/null || echo "0")

    if [ "$_total" -eq 0 ]; then
        echo "  평가 대상 없음"
    else
        echo "$EVAL_RESULTS" | python3 -c "
import sys, json

data = json.load(sys.stdin)
for e in data.get('evaluations', []):
    grade = e.get('grade', '')
    grade_icons = {
        'strongly_recommended': '★★★',
        'recommended': '★★ ',
        'notable': '★  ',
        'not_recommended': '   ',
    }
    icon = grade_icons.get(grade, '   ')
    score = e.get('weighted_score', 0)
    title = e.get('title', '')
    detail = e.get('detail', '')
    print(f'  {icon} [{score:.1f}] {title}')
    if detail:
        print(f'         {detail}')
    if e.get('skill_creator_eligible'):
        print(f'         -> skill-creator 연동 가능')
    print()

sr = data.get('strongly_recommended', 0)
r = data.get('recommended', 0)
n = data.get('notable', 0)
sc = data.get('skill_creator_eligible', 0)
print(f'  강력추천: {sr} / 추천: {r} / 참고: {n} / skill-creator 연동: {sc}')
" 2>/dev/null
    fi

    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
fi

exit 0
