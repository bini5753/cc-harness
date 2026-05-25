#!/bin/sh
# propagator/backup.sh — Create pre-propagation snapshot for a target project
# POSIX-compatible. Sources core/registry.sh. Delegates to checker/snapshot.sh.
# Usage: sh propagator/backup.sh <project_dir> [update_id]
#
# Outputs: snapshot_id on stdout
# Exit codes:
#   0 = snapshot created
#   1 = error
#   2 = usage error

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

. "$PROJECT_ROOT/core/registry.sh"

# ---------------------------------------------------------------------------
# Arguments
# ---------------------------------------------------------------------------

PROJ_DIR="${1:-}"
UPDATE_ID="${2:-propagate}"

if [ -z "$PROJ_DIR" ]; then
    echo "Usage: backup.sh <project_dir> [update_id]" >&2
    exit 2
fi

if [ ! -d "$PROJ_DIR" ]; then
    echo "ERROR: Directory not found: $PROJ_DIR" >&2
    exit 1
fi

PROJ_DIR="$(cd "$PROJ_DIR" && pwd)"

# ---------------------------------------------------------------------------
# Create snapshot via checker/snapshot.sh
# ---------------------------------------------------------------------------

require_registry || exit 1

LABEL="pre-propagate-${UPDATE_ID}"

# Delegate to snapshot.sh
SNAP_ID=$(sh "$PROJECT_ROOT/checker/snapshot.sh" create "$PROJ_DIR" "$LABEL")

if [ -z "$SNAP_ID" ]; then
    echo "ERROR: Failed to create propagation snapshot" >&2
    exit 1
fi

echo "$SNAP_ID"
