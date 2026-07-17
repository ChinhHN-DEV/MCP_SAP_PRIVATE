#!/usr/bin/env bash
# ===========================================================================
# Bootstrap installer for the SAP MCP-RFC bridge (macOS / Linux).
#
# Copy THIS ONE FILE to a new machine and run it. It clones the repo and runs
# setup.sh.
#
#   ./bootstrap.sh                    # uses REPO / DIR below
#   ./bootstrap.sh <git-url>          # override repo URL
#   ./bootstrap.sh <git-url> <dir>    # override URL + target folder
# ===========================================================================
set -euo pipefail

REPO="${1:-https://github.com/ChinhHN-DEV/MCP_SAP_PRIVATE.git}"
DIR="${2:-$HOME/MCP_SAP_PRIVATE}"

echo "=== SAP MCP-RFC bridge bootstrap ==="
echo "Repo:   $REPO"
echo "Target: $DIR"
echo

if ! command -v git >/dev/null 2>&1; then
  echo "[FAIL] git not installed. Install Xcode CLT ('xcode-select --install') or your package manager." >&2
  exit 1
fi

if [ -d "$DIR/.git" ]; then
  echo "Updating existing clone ..."
  git -C "$DIR" pull --ff-only
else
  echo "Cloning ..."
  git clone "$REPO" "$DIR"
fi

if [ ! -f "$DIR/setup.sh" ]; then
  echo "[FAIL] setup.sh not found in $DIR - is the REPO URL correct?" >&2
  exit 1
fi

echo
echo "Running setup ..."
bash "$DIR/setup.sh"
