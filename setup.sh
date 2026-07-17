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
  Darwin) OS=darwin; DYLD_VAR=DYLD_LIBRARY_PATH; SDK_LIB=libsapnwrfc.dylib; WHEEL_PLAT=macosx ;;
  *)      OS=linux;  DYLD_VAR=LD_LIBRARY_PATH;   SDK_LIB=libsapnwrfc.so;    WHEEL_PLAT=linux ;;
esac
PYRFC_VER=3.3.1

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
  # 1) use a vendored wheel matching this python + platform + arch, if present
  WHEEL="$(ls vendor/pyrfc-*-"$PYTAG"-*"$WHEEL_PLAT"*"$ARCH"*.whl 2>/dev/null | head -n1 || true)"
  # 2) otherwise auto-download the right wheel from the GitHub release. macOS
  #    wheel names embed a macOS version (e.g. macosx_14_0_arm64) that can't be
  #    guessed, so ask the release API for the exact asset URL.
  if [ -z "$WHEEL" ] && command -v curl >/dev/null 2>&1; then
    echo "Looking up a pyrfc wheel for $PYTAG/$WHEEL_PLAT/$ARCH ..."
    API="https://api.github.com/repos/SAP-archive/PyRFC/releases/tags/v${PYRFC_VER}"
    URL="$(curl -fsSL "$API" 2>/dev/null \
           | grep -oE 'https://[^"]+\.whl' \
           | grep -E "pyrfc-${PYRFC_VER}-${PYTAG}-${PYTAG}-${WHEEL_PLAT}[^\"]*${ARCH}\.whl" \
           | head -n1 || true)"
    if [ -n "$URL" ]; then
      WHEEL="vendor/$(basename "$URL")"
      echo "Downloading $(basename "$URL") ..."
      curl -fsSL "$URL" -o "$WHEEL" || { echo "[WARN] download failed" >&2; WHEEL=""; }
    fi
  fi
  if [ -n "$WHEEL" ] && [ -f "$WHEEL" ]; then
    echo "Installing $WHEEL"
    "$PYEXE" -m pip install --disable-pip-version-check --quiet "$WHEEL"
  else
    echo "[WARN] No pyrfc wheel found/downloadable for $PYTAG/$WHEEL_PLAT/$ARCH." >&2
    echo "       Browse https://github.com/SAP-archive/PyRFC/releases and put a" >&2
    echo "       matching .whl in vendor/, then re-run setup.sh." >&2
    echo "       (note: pyrfc $PYRFC_VER ships macOS wheels for arm64 only.)" >&2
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
  # SAP Note 2573790: Linux needs libstdc++.so.6 + the uuidd daemon.
  if [ "$OS" = linux ]; then
    if ! { ldconfig -p 2>/dev/null | grep -q 'libstdc++\.so\.6'; }; then
      echo "[WARN] libstdc++.so.6 not found - install your distro's C++ runtime" >&2
      echo "       (SAP Note 1021236) or pyrfc will fail to load the SDK." >&2
    fi
    command -v uuidd >/dev/null 2>&1 || \
      echo "[WARN] uuidd daemon not found - install & enable it (SAP Note 1391070)." >&2
  fi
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
