# Tepla 300 HMI specification (Weintek cMT3108XH, EasyBuilder Pro)

Status: draft for Thomas's review, 2026-12-08 (sizes corrected to 1280 × 800 after checking the EBPro model list). Builds on section 6 of the
[design doc](https://claude.ai/artifact/HqNpiFarqTmoPnWj8ooirx) and the tag contract
[`docs/GVL_HMI_v2.md`](../../docs/GVL_HMI_v2.md).

Who uses it: lab operators wearing gloves, on a resistive touch screen, and technicians with
little PLC experience who troubleshoot from it. So every screen says in words what the machine
is doing, every button is big, and nothing important is shown by colour alone.

Generated companions (do not edit by hand):
- [`driver_check.md`](driver_check.md): GVL_HMI against the Weintek CODESYS V3 driver limits (v2: no problems).

Working HTML prototype of these screens: [`hmi/prototype`](../prototype/README.md).
- [`state_texts.md`](state_texts.md) / [`state_texts.csv`](state_texts.csv): the text for every enum value.

---

## 1. Ground rules

### Touch and size (gloved, resistive)

The cMT3108XH is 10.1", 1280 × 800 px, about 5.9 px per mm (EBPro model list, checked 2026-12-08).

| Item | Minimum | Why |
|---|---|---|
| Button | 130 × 90 px (about 22 × 15 mm) | a gloved fingertip covers about 15 mm |
| Gap between buttons | 18 px (3 mm) | stops pressing the neighbour |
| Numeric entry field | 170 × 70 px | opens the keypad |
| Value text | 26 px | readable at arm's length |
| Label text | 22 px | |
| Status line (`statusText`) | 30 px bold | the most important text on the screen |

- One tap does one thing. No swipes, no double taps, no long-press except door jog (hold to move).
- Keypad popups use Weintek's large numeric keypad, with min/max limits set on the object so a
  wrong number is refused on the panel before it reaches the PLC.
- Resistive screens need firm presses: buttons show a pressed look and play the click sound.

### Colour (only for meaning)

Background and normal values are grey and dark text. Colour only appears when something needs
attention, so it stands out.

| Colour | Means | Used for |
|---|---|---|
| Grey | normal / off | background, idle devices, closed valves |
| Green | running / flowing / open, as intended | gas on, valve open, plasma on, state Running |
| Amber | waiting, held, manual, needs attention | Held, Manual mode, a device in manual |
| Red | alarm or fault | alarm banner, faulted device, Abort button |
| Blue | operator can enter a value | entry fields |

Every coloured indicator also has a word on it ("OPEN", "FAULT", "MANUAL"), so colour-blind users
and photos in a fault report still make sense.

### Buttons that talk to the PLC

| Kind | Weintek object | Tag behaviour | Example |
|---|---|---|---|
| Command | Bit switch, **Set ON** | HMI writes TRUE, PLC acts and clears it | `Cmd.start` |
| Hold-to-run | Bit switch, **Momentary** | TRUE while pressed | `Manual.doorJogOpen` |
| Choice | Multi-state switch | writes an INT | `Cmd.modeRequest` |
| Value | Numeric object | writes REAL/DINT with limits | `Set.basePressure_mbar` |

Never use Momentary for commands: a quick tap can come and go between PLC reads.
The PLC decides whether a command is allowed. The HMI also hides or greys out buttons that
would be refused (using `Sts.canStart`, `Sts.unitState`, `Manual.*.manualAllowed`) so operators
are not left wondering why nothing happened. After a command the HMI shows `Sts.lastResult` or
`Recipe.result` in words.

Confirmation popups (Weintek "Confirmation" option, 10 s timeout): Skip Step, Vent,
Door Open, Save Recipe, Apply Settings, Start Test. **Abort never asks** and is always enabled.

### Naming inside the EBPro project

- Windows: `10 Run`, `20 Recipes`, ... (number + plain name, see section 3).
- Objects get a comment in the EBPro "Description" field saying what they do, e.g.
  `Start button: writes GVL_HMI.Cmd.start, visible when Sts.canStart`.
- Macros: one job each, named for the job (`Heartbeat_1s`), with a comment block at the top.

---

## 2. Screen frame (on every screen)

Built in the Common Window so it is the same everywhere.

```
+--------------------------------------------------------------------------------------+
| [STATE BANNER: Running]  [MODE: Auto]   Recipe 3: O2 descum   Step 2 of 4   12:41:07  |  header, 0-90
| statusText: "Etching: 1 min 20 s left in step 2"                                      |  90-140
| [ALARM BAR: red, newest active alarm text + count, tap -> Alarms]  (hidden if none)   |  140-190
+--------------------------------------------------------------------------------------+
|                                                                                      |
|                               screen content (190-700)                               |
|                                                                                      |
+--------------------------------------------------------------------------------------+
|  RUN  | RECIPES | ALARMS | TRENDS | MANUAL | SETUP |  user: Operator [LOGIN] [ABORT] |  footer, 700-800
+--------------------------------------------------------------------------------------+
```

| Element | Tag(s) | Behaviour |
|---|---|---|
| State banner | `Sts.unitState` | multi-state indicator, text from `state_texts` (E_UnitState); colour: Running green, Held/Holding amber, Aborting/Aborted red, others grey |
| Mode | `Sts.unitMode` | Auto grey, Manual/Maintenance amber |
| Recipe / step | `Sts.recipeNumber`, `Sts.recipeName`, `Sts.stepNumber`, `Sts.stepCount` | "Step x of y" shown only while running |
| Status line | `Sts.statusText` | always visible, 24 px bold |
| Alarm bar | `Alarm.activeCount`, `Alarm.worstSeverity`, Event Log | shown when count > 0; flashes while any alarm is unacked; tap opens Alarms |
| Comm warning | heartbeat (section 5) | replaces the status line with "HMI cannot reach the PLC" |
| Version warning | `Sts.interfaceVersion` | if not 2: full-width red "HMI and PLC versions do not match (PLC v_, HMI v2). Call engineering." |
| Abort | `Cmd.abort` | red, 130 × 90, on every screen, no confirmation, all users |
| Nav buttons | change window | current screen highlighted; buttons above the user's level are greyed with a lock icon |

---

## 3. Screens and navigation

| # | Window | Opens from | Min. user level (EBPro class) | Replaces old screen |
|---|---|---|---|---|
| 4 | Common window (header, footer, Abort, alarm bar) | always shown | - | |
| 10 | Run | footer | Operator | Main |
| 20 | Recipes | footer | Operator (view, load, use for Start); Recipe Tech (A) for name, comment, vent after run, Save, Clear | Recipe |
| 22 | Recipe steps | Recipes, "Edit steps" | Recipe Tech (A) | Recipe |
| 30 | Alarms | footer, alarm bar | Operator | Alarm strings |
| 40 | Trends | footer | Operator | none |
| 45 | Manual | footer | Engineer (B) | Manual Control |
| 100 | Setup menu | footer | Operator (pages below are locked) | |
| 101 | Settings | Setup | Engineer (B) | Settings |
| 102 | Pressure control | Setup | Admin (C) | DSC Setup |
| 103 | Door setup | Setup | Admin (C) | Door Setup |
| 104 | System tests | Setup | Engineer (B), Maintenance mode | System tests |
| 105 | Analog scaling (note only, no tags yet) | Setup | Operator | Analog Settings (see section 7) |
| 106 | Users and about | Setup | Operator | Log out |
| 120 | Stop popup (stay under vacuum / vent) | Run, Stop | Operator | |
| 121 | Start locks popup | Run, "View Start Locks" | Operator | |
| 70 | Log in / log out popup (enlarged to 760x340 for gloves) | footer, Log in | - | |

Window numbers 50-90 belong to the demo base project (keypads, login, system windows), so the
app screens use 10-45 and 100-121.

Navigation is flat: every main screen is one tap from the footer; Setup pages are two taps.
Back always returns to Setup menu from a Setup page.

### 10 Run

Purpose: everything an operator needs for a normal run without leaving the screen.

```
+-------------------------------+--------------------------------------------+
|  CHAMBER PICTURE              |  PROCESS VALUES                            |
|  (Thomas's animation objects) |  Pressure   0.85 mbar   (sp 0.80)          |
|  door, vacuum valve, vent     |  Power      300 W        (sp 300)          |
|  valve, plasma glow, gas      |  Temp       42.1 C                         |
|  lines 1-4                    |  Endpoint   1.23   (start 1.40)            |
|                               |  Gas  name    sp    actual   state         |
|  Chamber: At base pressure    |   1  O2 500  200    198.7    ON            |
|  Door: Closed                 |   2  N2 500    0      0.0    off           |
|  Phase: Etching   1:20 left   |   3  ...                                   |
+-------------------------------+--------------------------------------------+
| [SELECT RECIPE] [START] [STOP] [HOLD/UNHOLD] [RESET] [PUMP DOWN] [VENT] [DOOR] |
+-------------------------------------------------------------------------------+
```

| Object | Tag | Shown / enabled when |
|---|---|---|
| Chamber state text | `Sts.chamberState` | always |
| Door picture + text | `Sts.doorClosed`, `Sts.doorOpen`, `Sts.doorMoving`, `Sts.doorFault`, `Sts.doorText` | always |
| Vacuum / vent valve pictures | `Sts.vacuumValveOpen`, `Sts.ventValveOpen` | always |
| Plasma glow | `Sts.plasmaOn` | always |
| Phase + time left | `Sts.stepPhase`, `Sts.stepRemaining_s`, `Sts.stepElapsed_s`, `Sts.runElapsed_s` | while running; time shown as m:ss |
| Pressure | `Sts.pressure_mbar`, `Sts.pressureSp_mbar`, `Sts.pressureCtlOk` | "CTRL FAULT" tag when not ok |
| Power | `Sts.forwardPower_W`, `Sts.powerSp_W` | |
| Temperature | `Sts.chamberTemp_C` | turns red above `Set.maxTemp_C` |
| Endpoint | `Sts.endpointSignal`, `Sts.endpointStart` | |
| Gas rows 1-4 | `Set.gasName`, `Sts.mfcSp_sccm`, `Sts.mfcFlow_sccm`, `Sts.mfcOn`, `Sts.mfcFault` | row greyed when off; "FAULT" red |
| Select recipe | popup 101 (pick list `Recipe.names`) → writes `Recipe.number`, then `Recipe.command` = SELECT | Idle, Stopped, Complete |
| Start | `Cmd.start` | visible when `Sts.canStart`; otherwise the same button shows a greyed play icon and "View Start Locks", and opens popup 102 listing `Sts.startBlockers` reasons |
| Stop | `Cmd.stop` or `Cmd.stopAndVent` | Execute, Held. The Stop popup offers "Stay under vacuum" (`Cmd.stop`) or "Vent to atmosphere" (`Cmd.stopAndVent`), plus Cancel. Both purge and pump back to base pressure first |
| Hold / Unhold | `Cmd.hold` / `Cmd.unhold` | Hold in Execute; Unhold in Held |
| Reset | `Cmd.reset` | Stopped, Aborted, Complete |
| Skip step | `Cmd.skipStep` (confirm) | Execute, Engineer and up |
| Pump down | `Cmd.pumpdown` | Idle/Stopped and chamber at atmosphere |
| Vent | `Cmd.vent` (confirm) | not Execute |
| Door open / close | `Cmd.doorOpen` (confirm) / `Cmd.doorClose` | open: `Sts.atAtmosphere`; one button that changes with door state |
| Safety | `Sts.safetyOk` | red "SAFETY CIRCUIT OPEN: check E-stop and door" when FALSE |

### 20 Recipes

Purpose: pick, view and edit the 20 stored recipes. Editing works on a copy in the PLC
(`GVL_HMI.Recipe.edit`); nothing changes the stored recipe until Save succeeds.

Layout: left column = recipe pick list (20 names, scroll by page buttons, not swipes);
right = header (name, comment) and **one step at a time** with `< Step n of 10 >` buttons and a
strip of 10 step boxes showing which are enabled. One step per page fits the 10" screen at
gloved sizes; a 10-column table would not.

| Object | Tag | Notes |
|---|---|---|
| Pick list | `Recipe.names` | tap a name → `Recipe.number` = n, `Recipe.command` = LOAD |
| Name, comment | `Recipe.edit.name`, `Recipe.edit.comment` | ASCII keyboard popup |
| After the run | `Recipe.edit.ventAfterRun` | toggle in the recipe header (on every step page): "STAY UNDER VACUUM" (default) or "VENT". The chamber always pumps back to base pressure first |
| Unsaved changes | `Recipe.editUnsaved` | amber "UNSAVED CHANGES" next to the step strip; "Use for Start" is refused until Save |
| Step enable | `...steps[n].enabled` | toggle "STEP ON / OFF" |
| End mode | `...steps[n].endMode` | 4-way multi-state switch; only the fields for that mode are shown |
| Gas 1-4 setpoints | `...steps[n].mfcSp_sccm[i]` | label from `Set.gasName`; limit 0 to `Set.mfcFullScale_sccm` |
| Pressure, alarm delay | `...pressureSp_mbar`, `...pressureAlarmDelay_s` | |
| Power on, power | `...powerEnabled`, `...powerSp_W` | |
| Process time | `...processTime_s` | label changes: "Step time" (time mode) or "Max wait" (endpoint modes) |
| Endpoint delay / level / slope / % | `...endpointDelay_s`, `...endpointLevel`, `...endpointSlope_pctPer10s`, `...endpointChange_pct` | only the one for the chosen mode |
| Overetch | `...overetch_s` | endpoint modes only |
| Buttons | `Recipe.command` = LOAD / VALIDATE / SAVE / CLEAR / SELECT | Save asks to confirm; all editing locked while running (`ERR_LOCKED`) |
| Result | `Recipe.result` | text from E_CmdResult, green OK / red error |
| Problem | `Recipe.problem` | red text under the result: why the last command failed, in words (empty when it worked) |

Arrays: every HMI array is `[0..n]` with element 0 unused, so step n is `steps[n]` (1-10) and gas i is
`mfcSp_sccm[i]` (1-4). Never place an object on element 0. Arrays of structs (`steps[n].…`) read
correctly on the panel (live test 2026-12-10).

### 30 Alarms

- Weintek **Alarm Display** for active alarms and **Event Display** for history (newest first).
- Ack all → `Cmd.alarmAck`. Reset → `Cmd.alarmReset` (Engineer).
- Each alarm row: time, number, plain-English text, and what to check ("Check the vent valve
  air supply"). The text lives in the EBPro Event Log, one entry per alarm bit:
  alarm *n* = bit (n MOD 16) of `Alarm.active[n / 16]`.
- History saved to the SD card, kept 90 days.
- Severity column from the alarm list (Warning / Blocks start / Hold / Abort).

Needs the alarm list (numbers, text, severity) from the Logic workstream. See section 7.

### 40 Trends

- One Trend Display, 10 min window, with page buttons for 1 min / 10 min / 1 h.
- Pens: pressure (mbar, log scale option), power (W), gas 1-4 (sccm), temperature (C), endpoint.
- Data Sampling every 1 s, saved to SD card as daily files, kept 90 days; Export to USB button.
- Each pen can be switched on/off with a big toggle (no tapping tiny legend items).

### 45 Manual

Only in Manual or Maintenance mode. A mode switch (`Cmd.modeRequest`: Auto / Manual /
Maintenance) is at the top; Maintenance needs Admin.

One row per device (`Manual.vacuumValve`, `ventValve`, `microwave`, `pressureControl`, `mfc1`..`mfc4`):

| Column | Tag | |
|---|---|---|
| Device name | | plain name, gas rows use `Set.gasName` |
| AUTO / MANUAL | `pbAuto` / `pbManual`, shows `inManual` | amber "MANUAL" when in manual |
| ON / OFF | `pbOn` / `pbOff`, shows `isOn` | enabled only when `inManual` |
| Setpoint | `Manual.mfcSp_sccm[i]`, `Manual.powerSp_W`, `Manual.pressureSp_mbar` | |
| Allowed | `manualAllowed` | greyed row with "locked by sequence" when FALSE |

The four buttons are **Set ON**; the PLC clears them after acting. The lamps (`inManual`,
`isOn`, `manualAllowed`) are written by the PLC only. Microwave and pressure control have no
AUTO / MANUAL buttons: the PLC ignores them there and `inManual` just follows `manualAllowed`.

Extra controls: throttle Open / Close / Halt / Home, door Jog Open / Jog Close (hold),
door Stop, door Reset Fault, "Ignore tolerances" switch (`Manual.ignoreTolerances`, amber banner while on).
Live values (pressure, flows, power) repeated on the right so the operator sees the effect.

### 101 Settings

All `GVL_HMI.Set` members except door and pressure-controller ones, grouped as in the struct:
Vacuum, Gas and pressure, Microwave power, Temperature. Each field has its unit and a one-line
hint (the tag comment). Edits only take effect after **Apply** (`Cmd.applySettings`, confirm);
`Sts.lastResult` shows whether the PLC accepted them.

### 102 Pressure control

`Set.pressureCtlType` (MKS T2BA RS-232 / Analog), `Set.pressureFullScale_mbar`,
throttle Open / Close / Halt / Home buttons, live `Sts.throttlePos_pct`, `Sts.pressureCtlOk`, Apply.

### 103 Door setup

Jog and initial-close speeds/accels/decels and `Set.doorInitialClosePulses`, `Set.doorAlarmDelay_s`;
live `Sts.doorPosition`, `Sts.doorCommOk`, `Sts.doorText`; jog buttons; Apply.

### 104 System tests

Maintenance mode only. Pick test (`Test.test`), MFC (`Test.mfc`, shown with its gas name),
flow (`Test.setpoint`), Start / Abort. Result panel: running/done, PASS/FAIL big, measured
value with limits (`Test.measured`, `Test.limitLow`, `Test.limitHigh`).

### 106 Users and about

Weintek user accounts, HMI project version, `Sts.interfaceVersion`, PLC IP, comm status.

---

## 4. Security (Weintek security levels)

| Level | Who | Can |
|---|---|---|
| Operator (no login) | lab users | run, select recipe, view everything, ack alarms, Abort |
| Recipe Tech | operators trusted to cycle and test recipes (Thomas, 2026-12-13) | + edit and save recipes |
| Engineer | process engineers | + Manual mode, Settings, reset alarms, skip step, system tests |
| Admin | Thomas / maintenance | + Maintenance mode, door and pressure setup, analog scaling, users |

EBPro build (TeplaHMI.cmtp): System Parameters > Security uses Enhanced security mode. Class A =
Recipe Tech, Class B = Engineer, Class C = Admin pages, plus the built-in Administrator account.
Accounts: `recipetech` (A), `engineer` (A, B), `admin` (all). The passwords are still the demo
values: **set real passwords before the panel goes to the customer.** Locked buttons show
a warning when touched; they are not hidden. Not locked yet in the build: alarm Reset and
Skip Step (Engineer), Analog scaling and Users pages (info only for now).

Auto logout back to Operator after 5 min without a touch (System Parameters > System > Auto
logout), close to the old 300 s timer.
Abort and alarm acknowledge are never locked.

---

## 5. HMI housekeeping logic

- **Heartbeat**: macro `Heartbeat_1s` (periodic, 1 s) adds 1 to `Cmd.heartbeat`
  (Modbus holding register 16, `4x-17`). It must run in the panel itself, never in a
  gateway, so it stops when the panel stops.
  If `Sts.heartbeatEcho` stops changing for 5 s the header shows "HMI cannot reach the PLC".
- **Hand control needs the heartbeat** (PLC rule from 2026-12-29): if `Cmd.heartbeat` doesn't
  change for 5 s, the PLC sets every `Manual.*.manualAllowed` to 0, hands all devices back to
  automatic and drops a held door jog. Running recipes and the door and pumpdown/vent
  sequences carry on. When the panel is back, the operator must press Manual and On again,
  so Manual (45) needs no extra logic, only the existing `manualAllowed` greying.
  The PLC uses the same counter to set `Sts.hmiCommOk`.
- **Version check**: show the version warning when `Sts.interfaceVersion` ≠ 1.
- **Start blockers popup**: one line per bit of `Sts.startBlockers` (bit text list needed from Logic).
- No other macros. Visibility/enable conditions use object settings, not scripts, so a technician
  can see why a button is grey from its properties.

---

## 6. Driver and tag import

> **2026-12-28: the real PLC (P2CDS-622) can't use the steps below.** It has no Symbol
> Configuration, so the CODESYS V3 driver can't see GVL_HMI. The panel uses **MODBUS TCP/IP**
> instead, with the PLC as the server on port 502. The register map is
> [`docs/hmi_modbus_map.md`](../../docs/hmi_modbus_map.md): holding register N = `4x-(N+1)`,
> input register N = `3x-(N+1)`, REAL = 2 registers (low word first;
> check one REAL on the bench before binding them all), STRING = 2 characters per register (first character in the low byte).
> The PLC side is `plc/src/hmi_modbus/hmi_modbus.st`. Rebinding the EBPro objects waits until
> Modbus is proven on the PLC. The CODESYS V3 steps stay here for a soft-PLC bench.


1. In CODESYS: Symbol Configuration with only `GVL_HMI` ticked (read/write), "Always update
   variables" = Enabled 2. Build → Generate Code. CODESYS writes
   `<project>.Device.Application.xml` in the project folder.
2. EBPro → System Parameters → Device → New → **CODESYS V3 (Ethernet)**, PLC IP, protocol
   **V3 TCP/IP, port 11740** (proven on the bench; V3 UDP/IP port 1740 is the other option).
   Enter the PLC device user name and password in the driver settings. Import Tags → pick that xml.
3. Check the imported list against `docs/GVL_HMI_v2.md`; every tag in the table should appear.
   1-based arrays would show as 0-based and one longer; v2 has none, so sizes should match the table.
4. Re-import after any GVL_HMI version bump.

**PLC settings the panel needs** (found on the bench 2026-12-10; without them the panel shows
"Device No Response" and hides every PLC object, and the PLC log says "No valid session to login"):

- CODESYS: Device → Communication Settings, logged out → Device menu → Security Settings →
  `CmpUserMgr` → `UserLogin_AuthenticationType` = **AUTO_NEGOTIATE** (default ONLY_ASYMMETRIC
  blocks the Weintek driver login). Do this on the real P2 PLC too.
- Careful with the password: 5 wrong logins lock the admin user for 1 hour (`UserLogin.Lock`).
- If the PLC is a Windows soft PLC: allow inbound UDP 1740-1743 and TCP 11740 from the panel's
  IP in Windows Firewall. The bench laptop has these rules, limited to the panel at 10.0.0.155.

Tested with EBPro 6.10.02.497, CODESYS V3 (Ethernet) driver V6.42, CODESYS SP22 Patch 3.

Reference: Weintek [CODESYS V3 (Ethernet) connection guide](https://dl.weintek.com/public/PLC_Connect_Guide/CODESYS_V3_Ethernet.pdf).

---

## 6a. GVL_HMI v4 screen changes (no throttle valve, 2 MFCs)

From the commissioning thread, 2026-12-28. Already in the HTML prototype; do these in EBPro.

- **Gas 3 and 4 hidden.** Only MFC 1 (N2) and MFC 2 (O2) are fitted (`GVL_Const.MFC_FITTED`).
  Hide gas lines 3 and 4 on Run (10), the Recipe step window (22), Manual (45) and the MFC
  choice on System tests (104). Keep the objects, just hidden, so a spare MFC can come back.
- **Throttle valve hidden.** `Set.pressureCtlType` = `NO_THROTTLE` (2) on this machine.
  Hide the throttle graphic and % on Run, the throttle panel and the Pressure control row on
  Manual, and the throttle buttons, position and controller lamp on 102. 102 gets a third
  choice, **None** (2), and the note "No throttle valve: gas flow alone sets the pressure."
  `Sts.throttlePos_pct` is always 100 and `Sts.pressureCtlOk` always TRUE.
- **Expected pressure.** In the recipe step, `pressureSp_mbar` is labelled
  **Expected pressure**: the pressure the gas flows should give, not a setpoint the PLC holds.
- **New setting `Set.pressureAlarm_pct`** (default 20 %) on Settings (101), labelled
  "Pressure alarm band": during a step, alarm if pressure is more than this % away from the
  step's expected pressure for longer than the step's pressure alarm delay.
- **Alarm 48** "Recipe step: chamber pressure outside its limit" (severity HOLD in the
  prototype; confirm against `docs/alarms.csv` when the commissioning thread commits it).
  Add it to the Event Log.
- Pressure gauge range: 102 label "Controller range" becomes "Pressure gauge range".
- `Sts.interfaceVersion` must read 4.
- **Gas interlock fix (pending Thomas's OK on the PLC, no register change):**
  - Alarm 49 "Chamber pressure gauge gives no signal" (pauses a run, blocks Start; on while
    the gauge is unwired). Add to the Event Log.
  - Manual: On is refused while an interlock is missing, and a lost interlock turns the
    output off. The device row text shows "MANUAL, off (On needs interlocks OK)" when
    `inManual` and not `isOn`, so the operator knows to press On again.
  - System tests (104): the PLC clears both limits at the start of each test. When
    `Test.limitLow` and `Test.limitHigh` are both 0, hide PASS/FAIL and the limits and show
    the measured value only.

## 7. Open items

| # | Item | Needs | Status |
|---|---|---|---|
| 1 | **Driver limits.** Weintek's guide says the CODESYS V3 driver does not support arrays of structs or arrays that don't start at 0. | Live test 2026-12-10 on the bench panel (driver V6.42): 1-based arrays read one element off (HMI `[1]` = PLC `[2]`); arrays of structs read correctly. Thomas chose GVL_HMI v2: all HMI arrays `[0..n]`, element 0 unused (Logic PR 4). | done (v2) |
| 2 | Alarm list: number, text, severity, "what to check" for alarms 0-127. | Logic: `docs/alarms.csv` / `docs/alarms.md`, generated from Alarms_PRG | delivered; Event Log will be generated from it |
| 3 | `Sts.startBlockers` bit meanings. | Logic: `docs/logic.md`, section "Start blockers" | delivered |
| 4 | Analog scaling screen has no tags in GVL_HMI v2. Scaling stays in CODESYS for now: values are guesses until the hardware is on the bench. Revisit then. | Thomas, with hardware | deferred |
| 5 | Recipes have 10 steps in the contract; the old HMI had 5. | Thomas confirmed 10 steps (2026-12-10) | done |
| 6 | Event Log on a bit of a WORD tag: confirm EBPro allows it with this driver (otherwise the PLC adds BOOLs). | test import | open |
| 7 | Layout and graphics follow Thomas's EBPro demo (`stspecvd_weintek.cmtp`, EBPro 6.10.02.300). Its picture library `valves_simple.plb` is missing from the laptop. | Thomas: the .plb file | demo received; Thomas will find the .plb later |
| 8 | Old HMI photos (`ClassOne\teplapictures`) to check nothing is missing. | laptop access | open |
