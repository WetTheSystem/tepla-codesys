# PLC logic: how it is built and how to load it

This is the Logic workstream from section 5 of the design doc. It sits on top of Thomas's IO layer
(`model` + `doC/diC/aiC/aoC/mfC` + `*_fxn`), which stays as it is.

## Files

| Source (`plc/src/`) | Import file (`plc/export/`) | What it is |
|---|---|---|
| `contract/00-20*.st` | `contract_v3.xml` | Shared types, GVL_HMI, GVL_Const |
| `contract/25_gvl_persist.st` | `contract_v3_persist.xml` | GVL_Persist. Goes under Application: CODESYS refuses a persistent list in the POU pool |
| `io/model.st`, `io/scaling_fxn.st` + baseline model_PRG | `io_model.xml` | Changes to Thomas's IO layer. Built by `tools/model_prg_export.py`; keeps his ObjectIds so the import replaces his objects |
| `logic/*.st` | `logic.xml` | New logic. Built by `tools/st2plcopen.py` |

Rebuild after editing a `.st` file:

```
python3 tools/st2plcopen.py plc/export/contract_v3.xml contract_v3 plc/src/contract/00_enums.st plc/src/contract/10_structs.st plc/src/contract/20_gvls.st
python3 tools/st2plcopen.py plc/export/contract_v3_persist.xml contract_v3_persist plc/src/contract/25_gvl_persist.st
python3 tools/model_prg_export.py plc/export/Tepla001_baseline.xml plc/export/io_model.xml plc/src/io/*.st
python3 tools/st2plcopen.py plc/export/logic.xml logic plc/src/logic/*.st
python3 tools/alarm_table.py plc/src/logic/30_alarms.st docs/alarms.csv docs/alarms.md
```

Then regenerate the text dumps in `plc/src/` (`logic_pous.txt`, `logic_types_and_gvl.txt`, `io_model_*.txt`).

## Loading into Tepla001

Import at the project root (select the project name first) unless it says Application.

1. `contract_v3.xml` (types, GVL_HMI, GVL_Const).
2. `contract_v3_persist.xml`, with **Application** selected.
3. `io_model.xml`. Let it replace `model`, `model_PRG`, `scaling_fxn`, `mfC_fxn`, `aiC_fxn` and `scanFirstScan_PRG`.
4. `logic.xml`. It adds a `logic` folder.
5. MainTask call order (Task Configuration > MainTask), top to bottom:
   `SimChamber_PRG` (does nothing unless `GVL_Sim.enabled`), `HmiInput_PRG`, `RecipeManager_PRG`, `DeviceSetup_PRG`, `Unit_PRG`,
   `RecipeExec_PRG`, `Interlocks_PRG`, `Vacuum_PRG`, `Gas_PRG`, `Pressure_PRG`, `Microwave_PRG`, `Door_PRG`,
   `SystemTests_PRG`, `ManualControl_PRG`, `scanFirstScan_PRG`, `model_PRG`, `Alarms_PRG`, `LightTower_PRG`, `HmiOutput_PRG`.
   Two programs must never drive the same output request bit.
6. Delete the old programs by hand (an import cannot delete objects). They are replaced as shown:
   - `monMFC_PRG` (by `Interlocks_PRG`)
   - `vacuumControl_PRG`, `vacuumControl_SFC` (by `Vacuum_PRG`)
   - `processControl_PRG`, `processControl_SFC` (by `RecipeExec_PRG` with `Gas_PRG`, `Pressure_PRG`, `Microwave_PRG`)
   - types `Recipe`, `RecipeStepParameters` and their folder `recipe_datatypes` (by the contract's recipe types)
   - in `GVL`, the 18 variables only those programs used: `message_vacuumControl`, `pumpdownOK`, `ventOK`,
     `button_resetSFCs`, `button_startProcess`, `button_stopProcess`, `button_startPumpdown`, `button_startVent`,
     `button_skipStep`, `button_pressOK`, `setting_crossoverPressure`, `setting_basePressure`,
     `setting_interlockPressure`, `setting_overventTime`, `blank_recipe`, `blank_step`, `default_recipes`, `loadedRecipe`.
     Keep `MFCS_ACTIVE`, `scanfirstscan`, `model` and every `local_*` channel (spares too: they are IO-mapped).
   `io_model.xml` already replaces `scanFirstScan_PRG` without its old `vacuumControl_SFC.SFCReset` network.
7. Build (F11). Tested 2026-12-09 on a copy of Tepla001 in CODESYS 3.5 SP22 P3 with the old programs deleted: 0 errors, 0 warnings; a full recipe ran to Complete in CODESYS simulation with `GVL_Sim` and no alarms.

## Scan order and why

1. `HmiInput_PRG`: takes HMI buttons into `GVL_Buttons.pressed` and clears them on the HMI side,
   so every button is TRUE for exactly one scan. Checks the HMI heartbeat. Saves Settings.
2. `DeviceSetup_PRG` (first scan only): names, `present`, interlock masks and scaling for every device.
3. `Unit_PRG`: machine state and mode. Modules read `GVL_Unit.state` and act on it.
4. `Interlocks_PRG`: every interlock bit (`permissives.1` and up) on every output, in one list.
5. Sequences, then `model_PRG` (Thomas's IO layer reads inputs and writes outputs).
6. `Alarms_PRG`: the alarm list. Every alarm is one `Alarm_FB` call with its text and what to check.
7. `LightTower_PRG`, then `HmiOutput_PRG`: copies live values to `GVL_HMI.Sts`.

## Conventions

- Do not name a variable `S` or `R`: they are reserved words in CODESYS ST (set/reset).
- Names ignore case: a local `recipeIsValid` hides the function `RecipeIsValid`. Never reuse a POU name.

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

## Interlock bits

An output turns on only when every bit of its `permissive_mask` is TRUE in `permissives`.
Bit .0 is the request (sequence or manual screen). Bits .1 and up are set in `Interlocks_PRG`.

| Output | Mask | .1 | .2 | .3 | .4 | .5 |
|---|---|---|---|---|---|---|
| `vac_valve` | 2#11 | vent valve closed | | | | |
| `vent_valve` | 2#111 | roughing valve closed | no gas on | | | |
| `ps_enable` (microwave) | 2#11_1111 | safety relay OK | door closed | under vacuum | gas on | no ABORT alarm |
| `mfc01-04.enabled` | 2#1111 | under vacuum | atmosphere switch off | not venting | | |
| lights, horn, `throttle_enable` | 2#1 | | | | | |

"Under vacuum" = atmosphere switch off and pressure below `interlockPressure_mbar`.

## Start blockers (`GVL_HMI.Sts.startBlockers`)

Start is accepted only when every bit is 0 (`Sts.canStart`). Bits 6-31 are spare and stay 0.

| Bit | Name in `GVL_Unit.blockers` | Meaning for the operator |
|---|---|---|
| 0 | `notAutoMode` | Switch to Auto mode |
| 1 | `notIdle` | Machine is not Idle: press Reset |
| 2 | `alarmOnList` | An alarm blocks Start: see the Alarms screen |
| 3 | `safetyRelayOpen` | E-stop pressed or safety relay open |
| 4 | `doorNotClosed` | Close the door |
| 5 | `noValidRecipe` | Selected recipe is empty or not 1-20 |

## Unit states

Modules follow `GVL_Unit.state`: EXECUTE = run the recipe; HOLDING/HELD = microwave and gas off;
STOPPING/COMPLETING = purge and vent; ABORTING = everything off now. The recipe executor reports
back through `GVL_Unit.allStepsDone`, `shutdownDone` and `resumeDone`. Mode changes are accepted only
in Stopped, Idle, Aborted or Complete. Reset also resets alarms. At Start the selected recipe is copied
to `GVL_Unit.runningRecipe`, so editing recipes during a run cannot change it.

## Fixes to Thomas's IO layer

| Object | Problem | Fix |
|---|---|---|
| `scaling_fxn` | ignored `inRawMin`/`inScaledMin`; stale output on a bad range | straight line through both end points; bad range = 0 |
| `mfC_fxn` | low flow limit used `+1`, so low = high and `flow_ok` was never TRUE (every MFC faulted after 5 s) | `low_limit := (1 - allowed_variance/100) * setpoint` |
| `mfC_fxn` | flow fault delay fixed at `T#5s` | uses the struct's own `fault_timeout` (ms), set from `mfcAlarmDelay_s` |
| `mfC_fxn` | setpoint `aoC_fxn` output not connected, so `out_setpoint` (the analog output) stayed 0 | connected to `out_setpoint` |
| `model_PRG`, `mfC_fxn` | every `diC_fxn`/`aiC_fxn` box had EN but no output pin, and CODESYS never calls such a box: no digital or analog input ever updated (found in simulation) | ENO pin added to every box (editor: Ladder > EN/ENO > ENO) |
| `aiC_fxn` | the limited result was written back to `scaled_out`, so `VALUE` (the reading everything uses) stayed 0 | the auto and manual `LIMIT` boxes write `aiC.VALUE` |
| `DeviceSetup_PRG` | the six digital inputs started in mode 0 (no `ACTIVE` until `diC_fxn` puts itself in auto) | set to mode 1 (auto) at startup, like the analog channels |
| `monMFC_PRG` | MFC 2 bits written twice, MFC 3 never | replaced by `Interlocks_PRG` |

## Pressure control and the serial port

`Pressure_PRG` supports the MKS T2BA over RS-232 (same commands as the old machine: O, C, H, J,
S1<setpoint>, D1, R6) and an analog controller. `Settings.pressureCtlType` picks one. Chamber pressure
always comes from the gauge input. Setpoint and position are % of full scale for the T2BA (MKS
convention, check on the real controller).

Before the T2BA can talk:
- In the device tree, set the P2CDS-622 serial port (RJ12 or terminal block) to RS232.
- Library Manager: add **CAA SerialCom** (namespace `COM`).
- Check `COM_PORT` and `BAUD_RATE` at the top of `T2baSerial_FB`. Neither is confirmed: the P2 port
  number is not in the device files and the old ProSoft settings were not in the .ACD.

`T2baSerial_FB` is the only place in the project that uses `ADR()`, because the serial library needs it.

## Door (AMCI SD4840E2 over Modbus TCP)

Device tree: CPU > Ethernet > Modbus TCP Client > Modbus TCP Server (drive IP, port 502) with one
channel: Read/Write Multiple Registers (FC23), 20 ms, read 10 registers from 0 into
`GVL_Door.fromDrive`, write 10 registers to 1024 from `GVL_Door.toDrive`. On the drive, select Modbus
TCP with AMCI NET Configurator.

`AmciDrive_FB` configures the drive at every power-up (the drive has no motor power until it is
configured), then runs jog, relative move, hold and reset errors. `Door_PRG` opens by jogging until
the open switch, and closes with a fast move of `doorInitialClosePulses` then a slow jog until the
closed switch, as the old machine did. The door only opens at atmosphere with the roughing valve closed.
Maintenance mode allows hold-to-jog from the Manual screen.

Drive settings and directions are the old Rockwell program's (from `Door_Driver:C` and its door
rungs): IN1 = drive E-stop (NC), 1000 steps/turn, start speed 50, 2.5 A, idle 20 %, loop gain 5;
open = CCW jog, close = +140000 relative move then CW jog. The old program used signed 32-bit
numbers over EtherNet/IP; this one keeps the drive's default multi-word format. The door open and
closed inputs are inverted as in the old program (`polarity := TRUE`).

## Recipe executor

`RecipeExec_PRG` runs `GVL_Unit.runningRecipe` (the copy locked at Start): pump down, then for each
enabled step: gas and pressure stable (timeout = the step's pressure alarm delay), microwave stable
(skipped for gas-only steps), etch until time or endpoint, overetch (endpoint steps only), microwave off.
After the last step, or on Stop: purge for `purgeTime_s`, then always pump back to base pressure
(PUMP_TO_BASE, with the vacuum module's timeouts and alarms). Vent only if `GVL_Unit.ventWhenDone`: the
recipe's `ventAfterRun` (default off) at the end of a run, or the HMI's Stop and Vent button. Plain Stop
leaves the chamber at base pressure. Stop is ignored when no recipe runs.
Etch time pauses while held; Unhold restores gas and power before the etch continues.
`Endpoint_FB`: EPD_SLOPE = change over 10 s below the limit; EPD_ABS = signal reaches the level from
whichever side it started; EPD_REL = signal moved the given % from the baseline taken when the
endpoint delay ends. An endpoint step that reaches its process time ends anyway and raises warning 100.

## System tests (Maintenance mode)

`SystemTests_PRG` runs the HMI Tests screen (`GVL_HMI.Test`). Every test pumps down first.
- LEAK_UP: roughing valve closed, 5 s settle, then pressure rise over `leakCheckTime_s`, in mbar/min.
  Passes at or below `leakAllowed_mbarPerMin`. Chamber state shows LEAK_CHECK meanwhile.
- MFC_FLOW: one MFC at the test flow; its own reading averaged over 10 s must be within its `mfcAlarm_pct`.
- MFC_PRESS: one MFC at the test flow; reports the chamber pressure averaged over 10 s. Passes against
  the low/high limits typed on the HMI, or just reports when no limits are typed.
Abort, an abort alarm or leaving Maintenance mode stops the test with gas off. `GVL_Tests.statusText`
says what the test is doing.

## Simulation (soft PLC or bench only)

`SimChamber_PRG` stands in for the machine when `GVL_Sim.enabled` is TRUE: it reads the output images
and writes the input images (`GVL.local_*`) through each device's own scaling, and `SimDoorDrive_PRG`
answers the AMCI drive registers. Pressure is a simple first-order model (pump, vent, gas load, leak,
analog throttle setpoint); MFC flow follows its setpoint; forward power follows its setpoint; the endpoint
signal falls while the plasma is on. `GVL_Sim` has switches to provoke faults (safety relay, microwave
alarm, door drive error, MFC flow scale, leak rate). Use pressure control type ANALOG in simulation:
the T2BA needs a real serial port. **Never enable it on the machine**: it overwrites the real inputs.

## Recipe manager

`RecipeManager_PRG` runs the Recipes screen: the HMI writes `GVL_HMI.Recipe.number` and `.command`
(LOAD, SAVE, VALIDATE, CLEAR, SELECT); the PLC answers in `.result` and clears `.command`.
SAVE and VALIDATE use `RecipeIsValid`, the same check `Unit_PRG` uses before Start; its `problem`
text says which step and value is wrong; it is shown on the HMI as `Recipe.problem` (cleared by the
next command) and in live view as `Unit_PRG.recipeProblem` for the selected recipe. SELECT is refused (ERR_LOCKED) while a recipe runs. Saving is allowed while running: the run
uses its own locked copy. `Recipe.names[1..20]` and `Recipe.selected` are refreshed every scan.

## GVL_HMI v2 (2026-12-10)

Tested on a cMT3162X with EBPro 6.10.02 (CODESYS V3 driver V6.42): the driver shifts 1-based arrays by
one, but arrays of structs line up. So in v2 every HMI array starts at 0 with element 0 unused (HMI
index = PLC index); arrays of structs stay. `HMI_INTERFACE_VERSION` = 2. Tag table: `docs/GVL_HMI_v3.md`.
`GVL_Persist.recipes` is not on the HMI and stays `[1..20]`, but its step type changed, so the first
download of v2 can reset saved recipes and settings to their defaults: write them down first.

## Commissioning: Weintek HMI login

The Weintek CODESYS V3 driver only logs in to the PLC after setting, in CODESYS,
Device > Security Settings > `CmpUserMgr.UserLogin_AuthenticationType` = `AUTO_NEGOTIATE`
(the default `ONLY_ASYMMETRIC` refuses it). Set it on the P2CDS-622 when the HMI is first connected.

## Manual screen

`ManualControl_PRG` runs `GVL_HMI.Manual` in Manual or Maintenance mode when no recipe runs (STOPPED,
IDLE, ABORTED or COMPLETE). Every interlock still applies.
- Roughing valve, vent valve and gas 1-4 use Thomas's doC manual mode through `ManualDevice_FB`:
  Manual/Auto/On/Off buttons go to `pb_manual`, `pb_auto`, `pb_menable`, `pb_mdisable`; in manual the
  On/Off state is the request bit `.0`. A gas in manual flows its manual setpoint (limited to full scale).
- Microwave and pressure control are switched through their modules (`GVL_Microwave.command`,
  `GVL_Pressure.command`), so stability checks and alarms still work; the power and pressure
  setpoints follow the screen while allowed.
- Leaving manual turns the microwave off and opens the throttle; doC devices return to auto by themselves.

## GVL_HMI v3 (2026-12-13, from Thomas's HMI review)

- `Cmd.stopAndVent`: Stop, then vent at the end. Plain `Cmd.stop` no longer vents: it purges and pumps
  back to base pressure.
- `ST_Recipe.ventAfterRun` (default FALSE) replaces `Set.ventAfterRecipe`: venting after a run is chosen per recipe.
- `Sts.held`: TRUE while the run is HELD (the HMI shows Continue instead of Hold).
- `Recipe.editUnsaved`: the edit screen has changes not saved to the recipe it came from. SELECT of that
  recipe is refused (ERR_INVALID, `Recipe.problem` = 'Recipe n has unsaved changes: press Save first').
- `HMI_INTERFACE_VERSION` = 3. Other changes with it: Abort stops the door (and blocks door jogging until
  Reset); the Aborted text reads 'Aborted. Press Reset to go to Stopped.'
- The recipe type changed again, so the first download can reset saved recipes and settings: note them first.
