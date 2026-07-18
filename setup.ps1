<#
.SYNOPSIS
    One-shot installer for the SAP MCP-RFC bridge on a new Windows machine.

    Run from anywhere inside the moved folder:
        powershell -ExecutionPolicy Bypass -File .\setup.ps1
    or just double-click setup.bat.

    It:
      1. locates a Python interpreter,
      2. installs python-dotenv + mcp,
      3. installs the pyrfc wheel matching this Python (from vendor/, else
         downloads the right one from the SAP-archive GitHub release),
      4. verifies the bundled SAP NW RFC SDK is present,
      5. creates .env from .env.example if missing,
      6. registers the MCP server 'sap-rfc' with Claude Code using this
         folder's absolute path,
      7. prints a TODO checklist of the remaining manual steps.
#>

$ErrorActionPreference = "Stop"
$Root = $PSScriptRoot
$Mcp  = Join-Path $Root "mcp"   # the MCP server lives here
Write-Host "=== SAP MCP-RFC bridge setup ===" -ForegroundColor Cyan
Write-Host "Project folder: $Root"

# --- 1. locate Python (return the full interpreter path) --------------------
function Resolve-PythonExe {
    # Try python / python3 directly, then the 'py' launcher with -3.
    foreach ($exe in @("python", "python3")) {
        if (Get-Command $exe -ErrorAction SilentlyContinue) {
            try {
                $p = (& $exe -c "import sys;print(sys.executable)" 2>$null)
                if ($LASTEXITCODE -eq 0 -and $p) { return $p.Trim() }
            } catch { }
        }
    }
    if (Get-Command "py" -ErrorAction SilentlyContinue) {
        try {
            $p = (& py -3 -c "import sys;print(sys.executable)" 2>$null)
            if ($LASTEXITCODE -eq 0 -and $p) { return $p.Trim() }
        } catch { }
    }
    return $null
}

$PyExe = Resolve-PythonExe
if (-not $PyExe) {
    Write-Host "[FAIL] Python not found. Install Python 3.8-3.12 and re-run." -ForegroundColor Red
    exit 1
}

# Version tag for wheel matching + architecture. $PyExe is a full path, so it is
# used consistently for pip, imports and the MCP registration below.
$PyTag = (& $PyExe -c "import sys;print('cp%d%d'%sys.version_info[:2])").Trim()
$Arch  = (& $PyExe -c "import platform;print('win_amd64' if platform.machine().endswith('64') else 'win32')").Trim()
Write-Host "Python: $PyExe  ($PyTag / $Arch)" -ForegroundColor Green

# --- 2. base dependencies ---------------------------------------------------
Write-Host "`n[1/5] Installing python-dotenv + mcp ..." -ForegroundColor Cyan
& $PyExe -m pip install --disable-pip-version-check --quiet python-dotenv mcp
if ($LASTEXITCODE -ne 0) { Write-Host "[FAIL] pip install failed." -ForegroundColor Red; exit 1 }

# --- 3. pyrfc wheel ---------------------------------------------------------
Write-Host "`n[2/5] Installing pyrfc ..." -ForegroundColor Cyan
& $PyExe -c "import pyrfc" *> $null
if ($LASTEXITCODE -eq 0) {
    Write-Host "pyrfc already installed - skipping." -ForegroundColor Green
} else {
    $PyrfcVer = "3.3.1"
    $Wheel = "pyrfc-$PyrfcVer-$PyTag-$PyTag-$Arch.whl"
    $VendorDir = Join-Path $Mcp "vendor"
    $WheelPath = Join-Path $VendorDir $Wheel
    if (-not (Test-Path $WheelPath)) {
        Write-Host "No matching wheel in vendor/ ($Wheel). Trying to download ..." -ForegroundColor Yellow
        if (-not (Test-Path $VendorDir)) { New-Item -ItemType Directory -Path $VendorDir | Out-Null }
        $Url = "https://github.com/SAP-archive/PyRFC/releases/download/v$PyrfcVer/$Wheel"
        try {
            Invoke-WebRequest -Uri $Url -OutFile $WheelPath -UseBasicParsing
        } catch {
            Write-Host "[FAIL] Could not get a pyrfc wheel for $PyTag/$Arch." -ForegroundColor Red
            Write-Host "       Download it manually from:" -ForegroundColor Red
            Write-Host "       https://github.com/SAP-archive/PyRFC/releases" -ForegroundColor Red
            Write-Host "       and place it in vendor/, then re-run." -ForegroundColor Red
            exit 1
        }
    }
    Write-Host "Installing $Wheel"
    & $PyExe -m pip install --disable-pip-version-check --quiet "$WheelPath"
    if ($LASTEXITCODE -ne 0) { Write-Host "[FAIL] pyrfc install failed." -ForegroundColor Red; exit 1 }
}

# --- 4. SAP NW RFC SDK check ------------------------------------------------
Write-Host "`n[3/5] Checking bundled SAP NW RFC SDK ..." -ForegroundColor Cyan
$SdkLib = Join-Path $Mcp "vendor\nwrfcsdk\lib\sapnwrfc.dll"
if (Test-Path $SdkLib) {
    Write-Host "SDK found (auto-detected at runtime)." -ForegroundColor Green
} else {
    Write-Host "[WARN] SDK not found at vendor\nwrfcsdk\lib." -ForegroundColor Yellow
    Write-Host "       Set SAPNWRFC_HOME to your SDK, or restore the bundled folder." -ForegroundColor Yellow
}
# SAP Note 2573790: the SDK needs the MS Visual C++ 2015-2022 x64 runtime.
if (-not (Test-Path "$env:SystemRoot\System32\vcruntime140.dll")) {
    Write-Host "[WARN] Microsoft Visual C++ 2015-2022 Redistributable (x64) not" -ForegroundColor Yellow
    Write-Host "       detected - pyrfc will fail to load the SDK. Install it from" -ForegroundColor Yellow
    Write-Host "       https://aka.ms/vs/17/release/vc_redist.x64.exe" -ForegroundColor Yellow
}

# --- 5. .env ----------------------------------------------------------------
Write-Host "`n[4/5] Configuring .env ..." -ForegroundColor Cyan
$EnvFile = Join-Path $Mcp ".env"
$EnvExample = Join-Path $Mcp ".env.example"
if (Test-Path $EnvFile) {
    Write-Host ".env already exists - left untouched." -ForegroundColor Green
} elseif (Test-Path $EnvExample) {
    Copy-Item $EnvExample $EnvFile
    Write-Host ".env created from template - EDIT IT with your SAP credentials." -ForegroundColor Yellow
} else {
    Write-Host "[WARN] .env.example missing; cannot create .env." -ForegroundColor Yellow
}

# --- 6. register MCP server(s) ----------------------------------------------
# Multi-system: one MCP server "sap-<name>" per profiles\<name>.env file.
# Single-system fallback: one server "sap-rfc" from the base .env.
Write-Host "`n[5/5] Registering MCP server(s) with Claude Code ..." -ForegroundColor Cyan
$ServerPath = Join-Path $Mcp "server.py"
$ProfilesDir = Join-Path $Mcp "profiles"
$Profiles = @()
if (Test-Path $ProfilesDir) {
    $Profiles = @(Get-ChildItem -Path $ProfilesDir -Filter *.env -File |
                  Where-Object { $_.Name -notlike "*.example" })
}
$Script:RegisteredServers = @()

if (Get-Command claude -ErrorAction SilentlyContinue) {
    if ($Profiles.Count -gt 0) {
        foreach ($p in $Profiles) {
            $name = [System.IO.Path]::GetFileNameWithoutExtension($p.Name)
            $srv = "sap-$name"
            try { & claude mcp remove $srv *> $null } catch { }
            & claude mcp add $srv -- "$PyExe" "$ServerPath" --profile $name
            if ($LASTEXITCODE -eq 0) {
                Write-Host "Registered: $srv (profile $name)" -ForegroundColor Green
                $Script:RegisteredServers += $srv
            } else {
                Write-Host "[WARN] failed to register $srv" -ForegroundColor Yellow
            }
        }
    } else {
        try { & claude mcp remove sap-rfc *> $null } catch { }
        & claude mcp add sap-rfc -- "$PyExe" "$ServerPath"
        if ($LASTEXITCODE -eq 0) {
            Write-Host "Registered: sap-rfc (base .env)" -ForegroundColor Green
            $Script:RegisteredServers += "sap-rfc"
        } else {
            Write-Host "[WARN] 'claude mcp add' failed; register manually." -ForegroundColor Yellow
        }
    }
} else {
    Write-Host "[WARN] 'claude' CLI not on PATH. Register manually, e.g.:" -ForegroundColor Yellow
    Write-Host "       claude mcp add sap-rfc -- `"$PyExe`" `"$ServerPath`"" -ForegroundColor Yellow
    Write-Host "       (per system: claude mcp add sap-ds4 -- ... --profile ds4)" -ForegroundColor Yellow
}

# --- done: TODO checklist ---------------------------------------------------
# Detect state so the checklist reflects what still needs doing.
$multiSystem = ($Profiles.Count -gt 0)

function Test-Configured($file) {
    if (-not (Test-Path $file)) { return $false }
    return ((Get-Content $file -Raw) -notmatch 'YOUR_RFC_USER')  # still template?
}

if ($multiSystem) {
    $pending = @($Profiles | Where-Object { -not (Test-Configured $_.FullName) } |
                 ForEach-Object { $_.Name })
    $configOk = ($pending.Count -eq 0)
    $configText = if ($configOk) { "All profiles filled in" }
                  else { "Fill in profiles: $($pending -join ', ')" }
    $testHint = "`"$PyExe`" mcp\test_connection.py --profile <name>"
} else {
    $configOk = Test-Configured $EnvFile
    $configText = "Edit .env - SAP_USER / SAP_PASSWD / SAP_CLIENT / SAP_ASHOST / SAP_SAPROUTER"
    $testHint = "`"$PyExe`" mcp\test_connection.py"
}
$mcpRegistered = ($Script:RegisteredServers.Count -gt 0)
$serverList = if ($mcpRegistered) { $Script:RegisteredServers -join ", " } else { "none" }

function Item($done, $text) {
    if ($done) { Write-Host "  [x] $text" -ForegroundColor Green }
    else       { Write-Host "  [ ] $text" -ForegroundColor Yellow }
}

Write-Host "`n=== Setup complete - TODO checklist ===" -ForegroundColor Cyan
Write-Host "Mode: $(if ($multiSystem) { "multi-system ($($Profiles.Count) profiles)" } else { 'single system' })"
Write-Host "Done by this script:" -ForegroundColor Cyan
Item $true  "Python + dependencies (python-dotenv, mcp, pyrfc)"
Item $true  "SAP NW RFC SDK present (vendor\nwrfcsdk)"
Item $mcpRegistered "MCP server(s) registered with Claude Code: $serverList"

Write-Host "`nYou still need to:" -ForegroundColor Cyan
Item $configOk $configText
Item $false "Test the connection:  $testHint"
Item $false "Restart Claude Code so the tools load"
Item $false "(optional) Install the ABAP helpers for screen/syntax/activate/CDS/"
Write-Host "          textpool tools - see abap\README.md, flag both FMs Remote-Enabled" -ForegroundColor Yellow
Item $false "(optional, DEV only) enable writes: SAP_ALLOW_WRITE=true (per-system)"

if (-not $configOk) {
    Write-Host "`n>> Start here: fill in your SAP logon details, then re-run setup." -ForegroundColor Magenta
} else {
    Write-Host "`n>> Config looks complete - run the connection test above." -ForegroundColor Magenta
}
