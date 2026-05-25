#!/usr/bin/env bash
set -euo pipefail

# cc-harness — First-time setup
# Usage: ./setup.sh

HARNESS_DIR="$(cd "$(dirname "$0")" && pwd)"
REGISTRY_DIR="${HARNESS_REGISTRY_DIR:-$HOME/.claude/harness-registry}"

echo "=== cc-harness Setup ==="
echo ""

# ---------------------------------------------------------------------------
# Prerequisites
# ---------------------------------------------------------------------------

echo "Checking prerequisites..."

if ! command -v jq >/dev/null 2>&1; then
  echo ""
  echo "ERROR: jq is required but not installed."
  echo "  macOS:  brew install jq"
  echo "  Ubuntu: sudo apt-get install jq"
  echo "  Other:  https://stedolan.github.io/jq/download/"
  exit 1
fi
echo "  jq $(jq --version)"

if ! command -v python3 >/dev/null 2>&1; then
  echo ""
  echo "ERROR: python3 is required but not installed."
  echo "  macOS:  brew install python3"
  echo "  Ubuntu: sudo apt-get install python3"
  echo "  Other:  https://www.python.org/downloads/"
  exit 1
fi
echo "  python3 $(python3 --version 2>&1 | awk '{print $2}')"

if ! command -v claude >/dev/null 2>&1; then
  echo ""
  echo "WARNING: Claude Code CLI ('claude') not found in PATH."
  echo "  Install: https://claude.ai/code"
  echo "  The harness files are ready — install Claude Code to use /harness commands."
  echo ""
fi

# ---------------------------------------------------------------------------
# Environment file
# ---------------------------------------------------------------------------

if [ ! -f "$HARNESS_DIR/.env" ]; then
  cp "$HARNESS_DIR/.env.example" "$HARNESS_DIR/.env"
  echo ""
  echo "Created .env from .env.example"
  echo "  Edit it if you need cloud/CI features (ANTHROPIC_API_KEY, GITHUB_TOKEN)."
fi

# ---------------------------------------------------------------------------
# Registry directory
# ---------------------------------------------------------------------------

echo ""
echo "Setting up harness registry at: $REGISTRY_DIR"

if [ -d "$REGISTRY_DIR" ]; then
  echo "  Registry already exists — skipping."
else
  mkdir -p "$REGISTRY_DIR"
  echo "  Created $REGISTRY_DIR"
fi

# Write schema-version marker so preflight checks pass
SCHEMA_FILE="$REGISTRY_DIR/schema-version.json"
if [ ! -f "$SCHEMA_FILE" ]; then
  cat > "$SCHEMA_FILE" <<'JSON'
{"schema_version":"1.0.0","harness_version":"0.1.0"}
JSON
  echo "  Wrote schema-version.json"
fi

# ---------------------------------------------------------------------------
# Make scripts executable
# ---------------------------------------------------------------------------

echo ""
echo "Setting executable bits on shell scripts..."
find "$HARNESS_DIR" -name "*.sh" -not -path "*/.git/*" | while read -r f; do
  chmod +x "$f"
done
echo "  Done."

# ---------------------------------------------------------------------------
# Optional: symlink SKILL.md into ~/.claude/skills/
# ---------------------------------------------------------------------------

CLAUDE_SKILLS_DIR="$HOME/.claude/skills"

if [ -d "$CLAUDE_SKILLS_DIR" ]; then
  LINK="$CLAUDE_SKILLS_DIR/cc-harness.md"
  if [ ! -e "$LINK" ]; then
    ln -s "$HARNESS_DIR/SKILL.md" "$LINK"
    echo ""
    echo "Linked SKILL.md -> $LINK"
    echo "  The /harness command is now available in all Claude Code sessions."
  else
    echo ""
    echo "Skill already linked at $LINK — skipping."
  fi
else
  echo ""
  echo "NOTE: $CLAUDE_SKILLS_DIR not found."
  echo "  To activate /harness commands, either:"
  echo "    a) mkdir -p $CLAUDE_SKILLS_DIR && ln -s $HARNESS_DIR/SKILL.md $CLAUDE_SKILLS_DIR/cc-harness.md"
  echo "    b) Add 'import \"$HARNESS_DIR/SKILL.md\"' to your project's CLAUDE.md"
fi

# ---------------------------------------------------------------------------
# Done
# ---------------------------------------------------------------------------

echo ""
echo "=== Setup complete! ==="
echo ""
echo "Next steps:"
echo "  1. If prompted above, edit .env with cloud/CI credentials."
echo "  2. Open a project in Claude Code and run:"
echo "       /harness init \"describe your project\""
echo "  3. Explore other commands:"
echo "       /harness audit      # Gap analysis"
echo "       /harness scout      # Discover new tools"
echo "       /harness cost       # Cost optimization"
echo ""
echo "  Using Claude Code? CLAUDE.md has all commands and architecture context."
echo "  Full docs: docs/PART1-architecture.md (Korean)"
