#!/usr/bin/env bash
# ===========================================================================
# One-shot installer for the SAP MCP-RFC bridge on macOS / Linux.
#
#   ./setup.sh
#
# It:
#   1. locates python3,
#   2. installs python-dotenv + mcp,
#   3. installs the pyrfc wheel matching this Python (from vendor/, else tells
#      you which one to fetch),
#   4. locates a SAP NW RFC SDK for THIS platform (the committed vendor/nwrfcsdk
#      is Windows-only — macOS/Linux need their own from the SAP portal),
#   5. creates .env from .env.example if missing,
#   6. registers one MCP server per profiles/<name>.env (else sap-rfc),
#   7. prints a TODO checklist.
# ===========================================================================
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

case "$(uname -s)" in
  Darwin) OS=darwin; DYLD_VAR=DYLD_LIBRARY_PATH; SDK_LIB=libsapnwrfc.dylib ;;
  *)      OS=linux;  DYLD_VAR=LD_LIBRARY_PATH;   SDK_LIB=libsapnwrfc.so ;;
esac

echo "=== SAP MCP-RFC bridge setup ($OS) ==="
echo "Project folder: $ROOT"

# --- 1. locate python3 -----------------------------------------------------
PYEXE=""
for c in python3 python; do
  if command -v "$c" >/dev/null 2>&1; then
    if p="$("$c" -c 'import sys;print(sys.executable)' 2>/dev/null)"; then
      PYEXE="$p"; break
    fi
  fi
done
if [ -z "$PYEXE" ]; then
  echo "[FAIL] python3 not found. Install Python 3.8-3.12 and re-run." >&2
  exit 1
fi
PYTAG="$("$PYEXE" -c 'import sys;print("cp%d%d"%sys.version_info[:2])')"
ARCH="$(uname -m)"   # arm64 / x86_64
echo "Python: $PYEXE  ($PYTAG / $ARCH)"

# --- 2. base dependencies --------------------------------------------------
echo
echo "[1/5] Installing python-dotenv + mcp ..."
"$PYEXE" -m pip install --disable-pip-version-check --quiet python-dotenv mcp

# --- 3. pyrfc wheel --------------------------------------------------------
echo
echo "[2/5] Installing pyrfc ..."
if "$PYEXE" -c 'import pyrfc' >/dev/null 2>&1; then
  echo "pyrfc already installed - skipping."
else
  # match a vendored wheel for this python + arch (macOS: macosx_*_<arch>)
  WHEEL="$(ls vendor/pyrfc-*-"$PYTAG"-*"$ARCH"*.whl 2>/dev/null | head -n1 || true)"
  if [ -n "$WHEEL" ]; then
    echo "Installing $WHEEL"
    "$PYEXE" -m pip install --disable-pip-version-check --quiet "$WHEEL"
  else
    echo "[WARN] No matching pyrfc wheel in vendor/ for $PYTAG/$ARCH." >&2
    echo "       Download it from the SAP-archive/PyRFC GitHub releases:" >&2
    echo "         https://github.com/SAP-archive/PyRFC/releases" >&2
    echo "       e.g. pyrfc-3.3.1-$PYTAG-$PYTAG-macosx_14_0_$ARCH.whl" >&2
    echo "       put it in vendor/ and re-run setup.sh." >&2
  fi
fi

# --- 4. SAP NW RFC SDK (platform-specific) ---------------------------------
echo
echo "[3/5] Locating SAP NW RFC SDK for $OS ..."
SDK_HOME="${SAPNWRFC_HOME:-}"
if [ -z "$SDK_HOME" ]; then
  for cand in "vendor/nwrfcsdk-$OS" "vendor/nwrfcsdk"; do
    if [ -f "$ROOT/$cand/lib/$SDK_LIB" ]; then SDK_HOME="$ROOT/$cand"; break; fi
  done
fi
if [ -n "$SDK_HOME" ] && [ -f "$SDK_HOME/lib/$SDK_LIB" ]; then
  echo "SDK found: $SDK_HOME"
else
  SDK_HOME=""
  echo "[WARN] No $OS SAP NW RFC SDK found (needs lib/$SDK_LIB)." >&2
  echo "       The committed vendor/nwrfcsdk is the WINDOWS SDK and will not" >&2
  echo "       work here. Download the $OS 'SAP NW RFC SDK 7.50' from the SAP" >&2
  echo "       Support Portal, unzip, and either:" >&2
  echo "         - place it at vendor/nwrfcsdk-$OS  (so lib/$SDK_LIB exists), or" >&2
  echo "         - export SAPNWRFC_HOME=/path/to/nwrfcsdk before re-running." >&2
fi

# --- 5. .env ---------------------------------------------------------------
echo
echo "[4/5] Configuring .env ..."
if [ -f .env ]; then
  echo ".env already exists - left untouched."
elif [ -f .env.example ]; then
  cp .env.example .env
  echo ".env created from template - EDIT IT (or use profiles/)."
fi

# --- 6. register MCP server(s) ---------------------------------------------
echo
echo "[5/5] Registering MCP server(s) with Claude Code ..."
SERVER="$ROOT/server.py"
REGISTERED=()
# env flags so the launched server can find the SDK dylibs on macOS/Linux
ENVFLAGS=()
if [ -n "$SDK_HOME" ]; then
  ENVFLAGS=(-e "SAPNWRFC_HOME=$SDK_HOME" -e "$DYLD_VAR=$SDK_HOME/lib")
fi

register() {  # $1 = server name, $2.. = extra server args
  local name="$1"; shift
  claude mcp remove "$name" >/dev/null 2>&1 || true
  if claude mcp add "$name" "${ENVFLAGS[@]}" -- "$PYEXE" "$SERVER" "$@"; then
    REGISTERED+=("$name")
    echo "Registered: $name"
  else
    echo "[WARN] failed to register $name" >&2
  fi
}

if command -v claude >/dev/null 2>&1; then
  shopt -s nullglob
  PROFILES=(profiles/*.env)
  shopt -u nullglob
  if [ ${#PROFILES[@]} -gt 0 ]; then
    for p in "${PROFILES[@]}"; do
      base="$(basename "$p" .env)"
      register "sap-$base" --profile "$base"
    done
  else
    register "sap-rfc"
  fi
else
  echo "[WARN] 'claude' CLI not on PATH. Register manually, e.g.:" >&2
  echo "  claude mcp add sap-rfc ${ENVFLAGS[*]} -- \"$PYEXE\" \"$SERVER\"" >&2
fi

# --- done: TODO checklist --------------------------------------------------
item() { if [ "$1" = 1 ]; then printf '  [x] %s\n' "$2"; else printf '  [ ] %s\n' "$2"; fi; }

SDK_OK=0; [ -n "$SDK_HOME" ] && SDK_OK=1
MCP_OK=0; [ ${#REGISTERED[@]} -gt 0 ] && MCP_OK=1

echo
echo "=== Setup complete - TODO checklist ==="
echo "Done by this script:"
item 1 "Python + dependencies (python-dotenv, mcp)"
item "$SDK_OK" "SAP NW RFC SDK for $OS present"
item "$MCP_OK" "MCP server(s) registered: ${REGISTERED[*]:-none}"
echo
echo "You still need to:"
item 0 "Fill in .env or profiles/<name>.env with your SAP logon"
item 0 "Test:  \"$PYEXE\" test_connection.py [--profile <name>]"
item 0 "Restart Claude Code so the tools load"
[ "$SDK_OK" = 1 ] || item 0 "Install the $OS SAP NW RFC SDK (see [3/5] above)"
