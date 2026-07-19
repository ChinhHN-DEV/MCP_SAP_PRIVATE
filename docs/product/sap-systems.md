# SAP Systems and Profiles

## Profile model

One MCP server instance per system profile. `mcp/sap/config.py` loads base
`mcp/.env` (shared policy, no credentials) then `mcp/profiles/<name>.env`
(credentials + per-system overrides, gitignored). setup.ps1 registers each
profile as MCP server `sap-<name>`.

## Known systems

| Profile | System | Role | Write policy | Verified |
| --- | --- | --- | --- | --- |
| `ds4` | S/4HANA DS4 (BASIS 758, kernel 793, HANA), client 310, via SAProuter | Development | writes gated by `SAP_ALLOW_WRITE` in `profiles/ds4.env` | read tools verified live 2026-07-17 |

Add a row here whenever a new `profiles/<name>.env` is created. QA/PROD
profiles must keep `SAP_ALLOW_WRITE=false`.

## Safety policy (applies to every profile)

- **Client-side write guard (hook)**: `.claude/settings.json` runs
  `scripts/hooks/guard-sap-writes.ps1` before every SAP write tool call and
  blocks any MCP server not in the script's `$WritableServers` allowlist
  (currently `sap-ds4`). When adding a QA/PROD profile, writes are blocked
  by default — do NOT add those servers to the allowlist.
- **Dependency risk**: pyrfc is archived upstream (SAP-archive/PyRFC);
  pinned vendored wheel, contingency in
  `docs/decisions/0009-pyrfc-archived-risk.md`. Keep pyrfc imports confined
  to `mcp/sap/connection.py`.

- `SAP_ALLOW_WRITE` — master write gate; off = read-only bridge.
- `SAP_TABLE_BLOCKLIST` — sensitive-table read block (defaults: USR02, PA0*,
  SECSTORE*, ... see `mcp/sap/tools.py`).
- `SAP_FM_DENYLIST` — FMs blocked in `sap_run_rfc` even with writes on
  (arbitrary ABAP, OS exec, raw SQL, mass delete, user admin).
- `SAP_ALLOWED_PACKAGES` — package whitelist for object creation; otherwise
  objects go to `$TMP`.

## Bridge prerequisites on a target system

To use the full toolset on a new system, install (SE37/SE80, group
`ZMCP_ADT_UTILS`, all remote-enabled — guide in `abap/README.md`):

1. `ZMCP_ADT_DISPATCH` — from `abap/zmcp_adt_dispatch.abap`.
2. `ZMCP_ADT_TEXTPOOL` — from `abap/zmcp_adt_textpool.abap` (flag
   Remote-Enabled).
3. `ZMCP_ADT_DDIC_TABL` / `_DTEL` / `_DOMA` / `_ACTIVATE` — from
   `abap/zmcp_adt_ddic_*.abap`; enable `sap_write_ddic` /
   `sap_delete_ddic` / `sap_activate_ddic` (DDIC objects over RFC).
   Not yet installed on DS4 as of 2026-07-19.

Without them, only the standard-FM tools work (read table/program/FM/class,
search, transports, dumps, where-used).

Known issue on DS4: the installed dispatcher's `cua_fetch`/`cua_write` declare
`TYPE TABLE OF rsmpe_tit` but need `rsmpe_titt` → CX_SY_DYN_CALL_ILLEGAL_TYPE.
Fix in SE80; the repo copy in `abap/` is already correct.
