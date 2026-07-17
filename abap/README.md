# ABAP helpers for the MCP-RFC bridge

Two remote-enabled function modules that run *inside* SAP and expose, over RFC,
capabilities that no standard RFC FM offers (screens, GUI status, syntax check,
activation, CDS source, ABAP Unit, text elements). The bridge calls them and
converts JSON ⇄ ABAP.

Install these on **any** SAP system you want the bridge to drive — that is how
you reuse the toolset across projects.

| File | Function module | Purpose |
|------|-----------------|---------|
| `zmcp_adt_dispatch.abap` | `ZMCP_ADT_DISPATCH` | Dynpro, GUI status, syntax check, activate, read CDS, unit tests, ATC |
| `zmcp_adt_textpool.abap` | `ZMCP_ADT_TEXTPOOL` | Read/write program text elements |

Both live in function group **`ZMCP_ADT_UTILS`**.

## Dependency
`/ui2/cl_json` (SAP_UI technology component) — present on S/4HANA and on ECC
systems with the UI2 add-on. If absent, replace the JSON (de)serialization with
your own converter.

## Install (SE80 / SE37)

1. **Create the function group** `ZMCP_ADT_UTILS` (SE80 → Function Group).
2. **Create function module `ZMCP_ADT_DISPATCH`** with this interface:
   - Processing type: **Remote-Enabled Module** ← required
   - Importing: `IV_ACTION TYPE STRING`, `IV_PARAMS TYPE STRING`
   - Exporting: `EV_SUBRC TYPE I`, `EV_MESSAGE TYPE STRING`, `EV_RESULT TYPE STRING`
   - Paste the body from `zmcp_adt_dispatch.abap` (it contains the FUNCTION…
     ENDFUNCTION plus all the FORM routines). Activate.
3. **Create function module `ZMCP_ADT_TEXTPOOL`** with this interface:
   - Processing type: **Remote-Enabled Module** ← required
   - Importing: `IV_ACTION TYPE STRING`, `IV_PROGRAM TYPE STRING`,
     `IV_LANGUAGE TYPE STRING`, `IV_TEXTPOOL_JSON TYPE STRING`
   - Exporting: `EV_SUBRC TYPE STRING`, `EV_MESSAGE TYPE STRING`,
     `EV_RESULT TYPE STRING`  ← note: EV_SUBRC is STRING here
   - Paste the body from `zmcp_adt_textpool.abap`. Activate.
4. Assign to a transport (or `$TMP` for a sandbox) and activate the group.

> Updating an existing install: paste the whole body over the current FM source
> and re-activate — `zmcp_adt_dispatch.abap` already includes the original
> Dynpro/CUA forms plus the newer actions.

## `ZMCP_ADT_DISPATCH` actions

Input `IV_PARAMS` is a JSON string; output `EV_RESULT` is JSON.

| Action | Read/Write | `IV_PARAMS` | ABAP used |
|--------|:---------:|-------------|-----------|
| `DYNPRO_READ`   | R | `{"program","dynpro"}` | `RPY_DYNPRO_READ` |
| `DYNPRO_INSERT` | W | `{"program","dynpro","dynpro_data"}` | `RPY_DYNPRO_INSERT` |
| `DYNPRO_DELETE` | W | `{"program","dynpro"}` | `RPY_DYNPRO_DELETE` |
| `CUA_FETCH`     | R | `{"program","language"}` | `RS_CUA_INTERNAL_FETCH` |
| `CUA_WRITE`     | W | `{"program","language","cua_data"}` | `RS_CUA_INTERNAL_WRITE` |
| `CUA_DELETE`    | W | `{"program"}` | `RS_CUA_DELETE` |
| `SYNTAX_CHECK`  | R | `{"program","source":[...]}` | `SYNTAX-CHECK FOR` |
| `ACTIVATE`      | W | `{"objects":[{"type","name"}]}` | `RS_WORKING_OBJECTS_ACTIVATE` |
| `READ_DDLS`     | R | `{"name","state"}` | `SELECT … FROM DDDDLSRC` |
| `RUN_UNIT_TESTS`| R | `{"class"}` | `CL_AUCV_TEST_RUNNER_STANDARD` |
| `ATC_CHECK`     | R | `{"object_type","object_name","variant"}` | `CL_SATC_API_FACTORY` (**stub**) |

## `ZMCP_ADT_TEXTPOOL` actions

| Action | Read/Write | Notes |
|--------|:---------:|-------|
| `READ`           | R | returns rows `{ID,KEY,ENTRY,LENGTH}` |
| `WRITE`          | W | `INSERT TEXTPOOL … STATE 'A'` (active) |
| `WRITE_INACTIVE` | W | `INSERT TEXTPOOL … STATE 'I'` (publishes on activation) |

`ID`: `I` text symbol · `S` selection text · `R` program title · `H` list heading.

## Notes / caveats

* **`ATC_CHECK` ships as a stub** (returns "not implemented"). ATC's programmatic
  API is release-specific — fill in `FORM atc_check` with `CL_SATC_API_FACTORY`
  for your system.
* **`RUN_UNIT_TESTS`** uses `CL_AUCV_TEST_RUNNER_STANDARD`; verify the method
  signatures in SE24 if it does not compile on your release.
* All write actions are additionally gated on the Python side by
  `SAP_ALLOW_WRITE=true`, so a read-only bridge cannot trigger them.
