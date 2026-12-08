# PLC logic: how it is built and how to load it

This is the Logic workstream from section 5 of the design doc. It sits on top of Thomas's IO layer
(`model` + `doC/diC/aiC/aoC/mfC` + `*_fxn`), which stays as it is.

## Files

| Source (`plc/src/`) | Import file (`plc/export/`) | What it is |
|---|---|---|
| `contract/00-20*.st` | `contract_v1.xml` | Shared types, GVL_HMI, GVL_Const |
| `contract/25_gvl_persist.st` | `contract_v1_persist.xml` | GVL_Persist. Goes under Application: CODESYS refuses a persistent list in the POU pool |
| `io/model.st`, `io/scaling_fxn.st` + baseline model_PRG | `io_model.xml` | Changes to Thomas's IO layer. Built by `tools/model_prg_export.py`; keeps his ObjectIds so the import replaces his objects |
| `logic/*.st` | `logic.xml` | New logic. Built by `tools/st2plcopen.py` |

Rebuild after editing a `.st` file:

```
python3 tools/st2plcopen.py plc/export/contract_v1.xml contract_v1 plc/src/contract/0*.st plc/src/contract/20_gvls.st
python3 tools/st2plcopen.py plc/export/contract_v1_persist.xml contract_v1_persist plc/src/contract/25_gvl_persist.st
python3 tools/model_prg_export.py plc/export/Tepla001_baseline.xml plc/export/io_model.xml plc/src/io/*.st
python3 tools/st2plcopen.py plc/export/logic.xml logic plc/src/logic/*.st
python3 tools/alarm_table.py plc/src/logic/30_alarms.st docs/alarms.csv docs/alarms.md
```

Then regenerate the text dumps in `plc/src/` (`logic_pous.txt`, `logic_types_and_gvl.txt`, `io_model_*.txt`).

## Loading into Tepla001

Import at the project root (select the project name first) unless it says Application.

1. `contract_v1.xml` (types, GVL_HMI, GVL_Const).
2. `contract_v1_persist.xml`, with **Application** selected.
3. `io_model.xml`. Let it replace `model`, `model_PRG` and `scaling_fxn`.
4. `logic.xml`. It adds a `logic` folder.
5. MainTask call order (Task Configuration > MainTask):
   `HmiInput_PRG`, then the existing programs unchanged, then `Alarms_PRG`, then `HmiOutput_PRG`.
   The old SFC programs stay in the task until the new sequences replace them (PR 6 removes them).
6. Build (F11). Tested 2026-12-08 on a copy of Tepla001 in CODESYS 3.5 SP22 P3: 0 errors, 0 warnings.

## Scan order and why

1. `HmiInput_PRG`: takes HMI buttons into `GVL_Buttons.pressed` and clears them on the HMI side,
   so every button is TRUE for exactly one scan. Checks the HMI heartbeat. Saves Settings.
2. Device and sequence programs (`model_PRG`, and later the unit and equipment modules).
3. `Alarms_PRG`: the alarm list. Every alarm is one `Alarm_FB` call with its text and what to check.
4. `HmiOutput_PRG`: copies live values to `GVL_HMI.Sts`.

## Conventions

- Do not name a variable `S` or `R`: they are reserved words in CODESYS ST (set/reset).

- `_PRG` = program, `_FB` = function block, plain name = function. Thomas's `_fxn` FBs keep their names.
- `GVL_HMI` is only read or written by `HmiInput_PRG`, `HmiOutput_PRG`, `Alarms_PRG` and (later) the
  modules that own a status text. Logic reads buttons from `GVL_Buttons.pressed`, never from `GVL_HMI.Cmd`.
- Settings the logic uses come from `GVL_Persist.settings` (saved copy), never from `GVL_HMI.Set` (screen copy).
- Times the operator sets are REAL seconds; `SecondsToTime()` turns them into a timer preset.

## Rockwell to CODESYS

| Rockwell | CODESYS here |
|---|---|
| AOI | Function block (`Alarm_FB`, Thomas's `doC_fxn`) |
| ALMD alarm instruction | `Alarm_FB`, one instance per alarm in `Alarms_PRG` |
| Controller-scope tags | GVLs (`GVL_HMI`, `GVL_Alarms`, `GVL_Buttons`) |
| Program-scope tags | `VAR` inside a program |
| `T4:0.PRE` in ms | `PT := T#5S` or `PT := SecondsToTime(x)` |
| Sequencer step number | `CASE state OF` on a named enum (from PR 2) |
| Periodic task program order | MainTask call order above |

## Alarms

The list is `Alarms_PRG` in `plc/src/logic/30_alarms.st`; `docs/alarms.csv` is generated from it for
the HMI event log. Number ranges: 0-19 safety and machine, 20-39 vacuum, 40-59 gas and pressure,
60-79 microwave, 80-99 door, 100-119 recipe and tests, 120-127 spare. Numbers never change once used.

An alarm latches after its condition has been TRUE for its delay, and stays on the list until Reset
with the cause gone. The unit reacts to `GVL_Alarms.summary`: `abortActive`, `holdActive`,
`startInhibitActive`.
