#!/bin/sh
# core/profiler.sh — Project profiler: analyzes a directory, generates profile JSON
# POSIX-compatible. Can be sourced or run standalone.  Dependencies: jq, python3
# Usage: profiler.sh "project description" [target-dir]

PROFILER_BASE_DIR="${PROFILER_BASE_DIR:-$(cd "$(dirname "$0")" && pwd)}"
PROFILES_DIR="$PROFILER_BASE_DIR/../profiles"
PROJECT_TYPES_FILE="$PROFILER_BASE_DIR/project-types.json"
TEMPLATE_RESOLVER="$PROFILER_BASE_DIR/template-resolver.py"

profiler_check_deps() {
    for _cmd in jq python3; do
        command -v "$_cmd" >/dev/null 2>&1 || { echo "ERROR: $_cmd required" >&2; return 1; }
    done
}

# Scan directory for file signatures, score each project type
profiler_scan_signatures() {
    _target="$1"; _description="$2"
    _num_types=$(jq '.types | length' "$PROJECT_TYPES_FILE")
    _best_type=""; _best_score=0; _idx=0
    while [ "$_idx" -lt "$_num_types" ]; do
        _type_id=$(jq -r ".types[$_idx].id" "$PROJECT_TYPES_FILE")
        _score=0
        _num_sigs=$(jq ".types[$_idx].file_signatures | length" "$PROJECT_TYPES_FILE")
        _sidx=0
        while [ "$_sidx" -lt "$_num_sigs" ]; do
            _sig=$(jq -r ".types[$_idx].file_signatures[$_sidx]" "$PROJECT_TYPES_FILE")
            case "$_sig" in
                *\**) [ -n "$(find "$_target" -maxdepth 2 -name "$(basename "$_sig")" 2>/dev/null | head -1)" ] && _score=$((_score + 1)) ;;
                */)   [ -d "$_target/$(echo "$_sig" | sed 's|/$||')" ] && _score=$((_score + 1)) ;;
                *)    [ -e "$_target/$_sig" ] && _score=$((_score + 1)) ;;
            esac
            _sidx=$((_sidx + 1))
        done
        if [ -n "$_description" ]; then
            _num_kw=$(jq ".types[$_idx].keywords | length" "$PROJECT_TYPES_FILE")
            _kidx=0; _desc_lower=$(echo "$_description" | tr 'A-Z' 'a-z')
            while [ "$_kidx" -lt "$_num_kw" ]; do
                _kw_lower=$(jq -r ".types[$_idx].keywords[$_kidx]" "$PROJECT_TYPES_FILE" | tr 'A-Z' 'a-z')
                case "$_desc_lower" in *"$_kw_lower"*) _score=$((_score + 2)) ;; esac
                _kidx=$((_kidx + 1))
            done
        fi
        [ "$_score" -gt "$_best_score" ] && { _best_score=$_score; _best_type="$_type_id"; }
        _idx=$((_idx + 1))
    done
    [ "$_best_score" -eq 0 ] && echo "hybrid" || echo "$_best_type"
}

profiler_detect_language() {
    _t="$1"
    _has() { [ -n "$(find "$_t" -maxdepth 3 "$@" 2>/dev/null | head -1)" ]; }
    _has -name '*.py' || [ -f "$_t/requirements.txt" ] || [ -f "$_t/pyproject.toml" ] || [ -f "$_t/setup.py" ] && { echo "python"; return; }
    _has -name '*.ts' -o -name '*.tsx' || [ -f "$_t/tsconfig.json" ] && { echo "typescript"; return; }
    _has -name '*.js' -o -name '*.jsx' || [ -f "$_t/package.json" ] && { echo "javascript"; return; }
    _has -name '*.go' || [ -f "$_t/go.mod" ] && { echo "go"; return; }
    _has -name '*.rs' || [ -f "$_t/Cargo.toml" ] && { echo "rust"; return; }
    _has -name '*.java' || [ -f "$_t/pom.xml" ] || [ -f "$_t/build.gradle" ] && { echo "java"; return; }
    echo "unknown"
}

profiler_detect_framework() {
    _t="$1"
    [ -n "$(find "$_t" -maxdepth 1 -name 'next.config.*' 2>/dev/null | head -1)" ] && { echo "nextjs"; return; }
    [ -n "$(find "$_t" -maxdepth 1 -name 'vite.config.*' 2>/dev/null | head -1)" ] && { echo "vite"; return; }
    [ -n "$(find "$_t" -maxdepth 1 -name 'nuxt.config.*' 2>/dev/null | head -1)" ] && { echo "nuxt"; return; }
    [ -f "$_t/manage.py" ] || [ -d "$_t/django" ] && { echo "django"; return; }
    [ -f "$_t/requirements.txt" ] && grep -qi 'flask' "$_t/requirements.txt" 2>/dev/null && { echo "flask"; return; }
    [ -f "$_t/requirements.txt" ] && grep -qi 'fastapi' "$_t/requirements.txt" 2>/dev/null && { echo "fastapi"; return; }
    [ -f "$_t/package.json" ] && grep -q '"express"' "$_t/package.json" 2>/dev/null && { echo "express"; return; }
    echo "null"
}

profiler_detect_database() {
    _t="$1"
    for _f in "$_t/docker-compose.yml" "$_t/docker-compose.yaml" "$_t/.env.example" "$_t/requirements.txt" "$_t/package.json"; do
        [ -f "$_f" ] || continue
        grep -qi 'postgres\|postgresql\|psycopg' "$_f" 2>/dev/null && { echo "postgresql"; return; }
        grep -qi 'mysql\|mariadb' "$_f" 2>/dev/null && { echo "mysql"; return; }
        grep -qi 'mongodb\|mongoose' "$_f" 2>/dev/null && { echo "mongodb"; return; }
        grep -qi 'redis' "$_f" 2>/dev/null && { echo "redis"; return; }
        grep -qi 'sqlite' "$_f" 2>/dev/null && { echo "sqlite"; return; }
    done
    echo "null"
}

profiler_count_files() {
    find "$1" -type f -not -path '*/node_modules/*' -not -path '*/.git/*' \
        -not -path '*/__pycache__/*' -not -path '*/venv/*' -not -path '*/.venv/*' \
        2>/dev/null | wc -l | tr -d ' '
}

profiler_complexity() {
    [ "$1" -lt 20 ] && { echo "low"; return; }
    [ "$1" -le 100 ] && { echo "medium"; return; }
    echo "high"
}

profiler_detect_harness() {
    _t="$1"; _cm="false"; _cml=0; _rf=0; _hk=0; _co=0; _ag=0
    if [ -f "$_t/CLAUDE.md" ]; then
        _cm="true"; _cml=$(wc -l < "$_t/CLAUDE.md" | tr -d ' ')
    fi
    if [ -d "$_t/.claude" ]; then
        _rf=$(find "$_t/.claude" -name '*.md' -type f 2>/dev/null | wc -l | tr -d ' ')
        _hk=$(find "$_t/.claude" -path '*/hooks/*' -type f 2>/dev/null | wc -l | tr -d ' ')
        _co=$(find "$_t/.claude" -path '*/commands/*' -type f 2>/dev/null | wc -l | tr -d ' ')
        _ag=$(find "$_t/.claude" -path '*/agents/*' -type f 2>/dev/null | wc -l | tr -d ' ')
    fi
    printf '{"claude_md":%s,"claude_md_lines":%d,"rules_files":%d,"hooks":%d,"commands":%d,"agents":%d,"mcp":[],"plugins":[]}' \
        "$_cm" "$_cml" "$_rf" "$_hk" "$_co" "$_ag"
}

# Main profiler: generates full profile JSON
profiler_generate() {
    _desc="$1"; _target="${2:-.}"; _target=$(cd "$_target" && pwd)
    profiler_check_deps || return 1

    _project_type=$(profiler_scan_signatures "$_target" "$_desc")
    _default_profile=$(jq -r --arg t "$_project_type" '.types[] | select(.id == $t) | .default_profile' "$PROJECT_TYPES_FILE")
    [ -z "$_default_profile" ] || [ "$_default_profile" = "null" ] && _default_profile="api-backend"

    _language=$(profiler_detect_language "$_target")
    _framework=$(profiler_detect_framework "$_target")
    _database=$(profiler_detect_database "$_target")
    _file_count=$(profiler_count_files "$_target")
    _complexity=$(profiler_complexity "$_file_count")
    _harness_json=$(profiler_detect_harness "$_target")
    _project_id=$(basename "$_target" | tr ' ' '-' | tr 'A-Z' 'a-z')
    _categories="[\"$_project_type\"]"

    _type_template="$PROFILES_DIR/defaults/${_default_profile}.json"
    _base_template="$PROFILES_DIR/base.json"
    if [ -f "$_type_template" ] && [ -f "$_base_template" ]; then
        _merged=$(python3 "$TEMPLATE_RESOLVER" resolve --base "$_base_template" --type "$_type_template" 2>/dev/null)
        _inherited="${_default_profile}@base"
    else
        _merged="{}"; _inherited="none"
    fi

    _fw_val="null"; [ "$_framework" != "null" ] && _fw_val="\"$_framework\""
    _db_val="null"; [ "$_database" != "null" ] && _db_val="\"$_database\""

    echo "$_merged" | jq \
        --arg pid "$_project_id" --arg ptype "$_project_type" --argjson cats "$_categories" \
        --arg lang "$_language" --argjson fw "$_fw_val" --argjson db "$_db_val" \
        --arg comp "$_complexity" --argjson harness "$_harness_json" --arg inherited "$_inherited" \
        '. + {
            project_id: $pid, project_type: $ptype, categories: $cats,
            stack: { language: $lang, framework: $fw, database: $db },
            complexity: $comp, existing_harness: $harness, inherited_from: $inherited
        }'
}

# Standalone execution
if [ "$(basename "$0")" = "profiler.sh" ]; then
    [ $# -lt 1 ] && { echo "Usage: profiler.sh \"project description\" [target-dir]" >&2; exit 1; }
    profiler_generate "$1" "${2:-.}"
fi
