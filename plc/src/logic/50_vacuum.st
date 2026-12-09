// Vacuum equipment module: pumps the chamber down and vents it.
// It is the only code that requests the roughing valve and the vent valve (permissives.0).
// Anyone may ask for a pumpdown or a vent by writing GVL_Vacuum.command; Vacuum_PRG takes the
// command and sets it back to NONE. The HMI Pumpdown/Vent buttons are accepted when no recipe runs.

{attribute 'qualified_only'}
{attribute 'strict'}
TYPE E_VacuumCommand :
(
    NONE     := 0,  // nothing asked
    PUMPDOWN := 1,  // pump the chamber down to base pressure
    VENT     := 2,  // vent the chamber to atmosphere
    CLOSE    := 3   // close both valves and stop where we are
) INT;
END_TYPE

{attribute 'qualified_only'}
{attribute 'strict'}
TYPE E_VacuumStep :
(
    IDLE                       := 0,   // waiting for a command, both valves closed
    WAIT_FOR_DOOR_CLOSED       := 10,  // pumpdown: door closed switch must be made
    OPEN_ROUGHING_VALVE        := 11,  // pumpdown: vent closed, roughing valve opening
    WAIT_FOR_CROSSOVER         := 12,  // pumpdown: pressure must fall below crossover (proves the door sealed)
    WAIT_FOR_BASE_PRESSURE     := 13,  // pumpdown: pressure must fall below base pressure
    AT_BASE_PRESSURE           := 14,  // pumpdown done: roughing valve stays open
    CLOSE_ROUGHING_VALVE       := 20,  // vent: roughing valve closing
    WAIT_FOR_ATMOSPHERE        := 21,  // vent: vent valve open, waiting for the atmosphere switch
    OVERVENT                   := 22,  // vent: keep venting a few seconds so the door releases
    AT_ATMOSPHERE              := 23,  // vent done: both valves closed
    FAULTED                    := 90   // a step timed out; both valves closed; see statusText
) INT;
END_TYPE

{attribute 'qualified_only'}
VAR_GLOBAL
    command       : E_VacuumCommand;  // write PUMPDOWN, VENT or CLOSE; Vacuum_PRG clears it
    step          : E_VacuumStep;     // what the vacuum module is doing now
    atBasePressure : BOOL;            // pumpdown finished and the chamber is still below base pressure
    atAtmosphere  : BOOL;             // vent finished
    // Faults (each one is an alarm in Alarms_PRG). Cleared by the next command or by alarm Reset.
    doorNotClosedTimeout   : BOOL;    // door was not closed within the time allowed
    valveDidNotMove        : BOOL;    // a valve did not report open/closed in time
    crossoverNotReached    : BOOL;    // pressure never fell below crossover: door seal or pump
    basePressureNotReached : BOOL;    // pressure never reached base pressure in pumpdownTimeout_s
    atmosphereNotReached   : BOOL;    // atmosphere switch did not make in ventTimeout_s
END_VAR
// object: GVL_Vacuum

PROGRAM Vacuum_PRG
VAR
    stepTimer   : TON;           // time in the current step
    lastStep    : E_VacuumStep;  // step on the previous scan, to restart stepTimer
    newCommand  : E_VacuumCommand; // command taken this scan
    recipeRunning : BOOL;        // unit is in a state where the recipe owns the vacuum
    shutDown    : BOOL;          // unit is aborting: close both valves
    pressure    : REAL;          // chamber pressure, mbar
END_VAR
VAR CONSTANT
    DOOR_TIMEOUT  : TIME := T#10S;  // door must be closed within this after Pumpdown
    VALVE_TIMEOUT : TIME := T#5S;   // a valve must report its new position within this
END_VAR

pressure := GVL.model.press_gauge.VALUE;
recipeRunning := GVL_Unit.state <> E_UnitState.IDLE AND GVL_Unit.state <> E_UnitState.STOPPED
             AND GVL_Unit.state <> E_UnitState.COMPLETE AND GVL_Unit.state <> E_UnitState.ABORTED
             AND GVL_Unit.state <> E_UnitState.UNDEFINED;
shutDown := GVL_Unit.state = E_UnitState.ABORTING;  // once Aborted, the operator may pump or vent again

// ---------- take a command ----------

// HMI buttons only when no recipe is running (the recipe executor commands vacuum during a run)
IF NOT recipeRunning THEN
    IF GVL_Buttons.pressed.pumpdown THEN
        GVL_Vacuum.command := E_VacuumCommand.PUMPDOWN;
    ELSIF GVL_Buttons.pressed.vent THEN
        GVL_Vacuum.command := E_VacuumCommand.VENT;
    END_IF
END_IF
// Abort: close both valves and leave the chamber as it is
IF shutDown AND GVL_Vacuum.step <> E_VacuumStep.IDLE AND GVL_Vacuum.step <> E_VacuumStep.FAULTED THEN
    GVL_Vacuum.command := E_VacuumCommand.CLOSE;
END_IF

newCommand := GVL_Vacuum.command;
GVL_Vacuum.command := E_VacuumCommand.NONE;
// A new command or the alarm Reset button clears the old faults (the step stays FAULTED until a new command)
IF newCommand <> E_VacuumCommand.NONE OR GVL_Buttons.pressed.alarmReset OR GVL_Buttons.pressed.reset THEN
    GVL_Vacuum.doorNotClosedTimeout := FALSE;
    GVL_Vacuum.valveDidNotMove := FALSE;
    GVL_Vacuum.crossoverNotReached := FALSE;
    GVL_Vacuum.basePressureNotReached := FALSE;
    GVL_Vacuum.atmosphereNotReached := FALSE;
END_IF
IF newCommand <> E_VacuumCommand.NONE THEN
    CASE newCommand OF
        E_VacuumCommand.PUMPDOWN: GVL_Vacuum.step := E_VacuumStep.WAIT_FOR_DOOR_CLOSED;
        E_VacuumCommand.VENT:     GVL_Vacuum.step := E_VacuumStep.CLOSE_ROUGHING_VALVE;
        E_VacuumCommand.CLOSE:    GVL_Vacuum.step := E_VacuumStep.IDLE;
    END_CASE
END_IF

// ---------- time in step ----------

IF GVL_Vacuum.step <> lastStep THEN
    stepTimer(IN := FALSE);
    lastStep := GVL_Vacuum.step;
END_IF
stepTimer(IN := TRUE, PT := T#24H);

// ---------- the steps ----------

CASE GVL_Vacuum.step OF

E_VacuumStep.IDLE:
    // Waiting for a command; both valves closed
    GVL_HMI.Sts.vacuumText := 'Vacuum idle, valves closed';
    GVL.model.vac_valve.permissives.0 := FALSE;
    GVL.model.vent_valve.permissives.0 := FALSE;

E_VacuumStep.WAIT_FOR_DOOR_CLOSED:
    // Pumpdown starts only with the door closed
    GVL_HMI.Sts.vacuumText := 'Pumpdown: close the door';
    GVL.model.vent_valve.permissives.0 := FALSE;
    GVL.model.vac_valve.permissives.0 := FALSE;
    IF GVL.model.door_switch.ACTIVE THEN
        GVL_Vacuum.step := E_VacuumStep.OPEN_ROUGHING_VALVE;
    ELSIF stepTimer.ET > DOOR_TIMEOUT THEN
        GVL_Vacuum.doorNotClosedTimeout := TRUE;
        GVL_Vacuum.step := E_VacuumStep.FAULTED;
    END_IF

E_VacuumStep.OPEN_ROUGHING_VALVE:
    // Vent closed, roughing valve open
    GVL_HMI.Sts.vacuumText := 'Pumpdown: opening roughing valve';
    GVL.model.vent_valve.permissives.0 := FALSE;
    GVL.model.vac_valve.permissives.0 := TRUE;
    IF GVL.model.vac_valve.ACTIVE THEN
        GVL_Vacuum.step := E_VacuumStep.WAIT_FOR_CROSSOVER;
    ELSIF stepTimer.ET > VALVE_TIMEOUT THEN
        GVL_Vacuum.valveDidNotMove := TRUE;
        GVL_Vacuum.step := E_VacuumStep.FAULTED;
    END_IF

E_VacuumStep.WAIT_FOR_CROSSOVER:
    // Pressure falling below crossover proves the door sealed and the pump is working
    GVL_HMI.Sts.vacuumText := 'Pumpdown: roughing the chamber';
    GVL.model.vac_valve.permissives.0 := TRUE;
    IF pressure < GVL_Persist.settings.crossoverPressure_mbar AND NOT GVL.model.atm_switch.ACTIVE THEN
        GVL_Vacuum.step := E_VacuumStep.WAIT_FOR_BASE_PRESSURE;
    ELSIF stepTimer.ET > SecondsToTime(GVL_Persist.settings.pumpdownTimeout_s) THEN
        GVL_Vacuum.crossoverNotReached := TRUE;
        GVL_Vacuum.step := E_VacuumStep.FAULTED;
    END_IF

E_VacuumStep.WAIT_FOR_BASE_PRESSURE:
    // Keep pumping until base pressure
    GVL_HMI.Sts.vacuumText := 'Pumpdown: pumping to base pressure';
    GVL.model.vac_valve.permissives.0 := TRUE;
    IF pressure < GVL_Persist.settings.basePressure_mbar THEN
        GVL_Vacuum.step := E_VacuumStep.AT_BASE_PRESSURE;
    ELSIF stepTimer.ET > SecondsToTime(GVL_Persist.settings.pumpdownTimeout_s) THEN
        GVL_Vacuum.basePressureNotReached := TRUE;
        GVL_Vacuum.step := E_VacuumStep.FAULTED;
    END_IF

E_VacuumStep.AT_BASE_PRESSURE:
    // Pumpdown done; keep the roughing valve open (gas steps pump through it)
    GVL_HMI.Sts.vacuumText := 'At base pressure, pumping';
    GVL.model.vac_valve.permissives.0 := TRUE;

E_VacuumStep.CLOSE_ROUGHING_VALVE:
    // Vent starts by closing the roughing valve
    GVL_HMI.Sts.vacuumText := 'Vent: closing roughing valve';
    GVL.model.vac_valve.permissives.0 := FALSE;
    GVL.model.vent_valve.permissives.0 := FALSE;
    IF NOT GVL.model.vac_valve.ACTIVE THEN
        GVL_Vacuum.step := E_VacuumStep.WAIT_FOR_ATMOSPHERE;
    ELSIF stepTimer.ET > VALVE_TIMEOUT THEN
        GVL_Vacuum.valveDidNotMove := TRUE;
        GVL_Vacuum.step := E_VacuumStep.FAULTED;
    END_IF

E_VacuumStep.WAIT_FOR_ATMOSPHERE:
    // Vent valve open until the atmosphere switch makes
    GVL_HMI.Sts.vacuumText := 'Vent: venting to atmosphere';
    GVL.model.vent_valve.permissives.0 := TRUE;
    IF GVL.model.atm_switch.ACTIVE THEN
        GVL_Vacuum.step := E_VacuumStep.OVERVENT;
    ELSIF stepTimer.ET > SecondsToTime(GVL_Persist.settings.ventTimeout_s) THEN
        GVL_Vacuum.atmosphereNotReached := TRUE;
        GVL_Vacuum.step := E_VacuumStep.FAULTED;
    END_IF

E_VacuumStep.OVERVENT:
    // Keep venting a little longer so the door is not held shut by vacuum
    GVL_HMI.Sts.vacuumText := 'Vent: overventing';
    GVL.model.vent_valve.permissives.0 := TRUE;
    IF stepTimer.ET > SecondsToTime(GVL_Persist.settings.overventTime_s) THEN
        GVL_Vacuum.step := E_VacuumStep.AT_ATMOSPHERE;
    END_IF

E_VacuumStep.AT_ATMOSPHERE:
    // Vent done; both valves closed
    GVL_HMI.Sts.vacuumText := 'At atmosphere';
    GVL.model.vent_valve.permissives.0 := FALSE;
    GVL.model.vac_valve.permissives.0 := FALSE;

E_VacuumStep.FAULTED:
    // A step timed out: both valves closed. The alarm says which; send Pumpdown or Vent to retry
    GVL_HMI.Sts.vacuumText := 'Vacuum fault: see alarms, then Pumpdown or Vent to retry';
    GVL.model.vent_valve.permissives.0 := FALSE;
    GVL.model.vac_valve.permissives.0 := FALSE;

ELSE
    GVL_Vacuum.step := E_VacuumStep.FAULTED;
END_CASE

// ---------- results for other modules and the HMI ----------

GVL_Vacuum.atBasePressure := GVL_Vacuum.step = E_VacuumStep.AT_BASE_PRESSURE
                         AND pressure < GVL_Persist.settings.basePressure_mbar;
GVL_Vacuum.atAtmosphere := GVL_Vacuum.step = E_VacuumStep.AT_ATMOSPHERE;

IF GVL.model.atm_switch.ACTIVE AND NOT GVL.model.vent_valve.ACTIVE THEN
    GVL_HMI.Sts.chamberState := E_ChamberState.ATMOSPHERE;
ELSIF GVL_Vacuum.step = E_VacuumStep.OPEN_ROUGHING_VALVE OR GVL_Vacuum.step = E_VacuumStep.WAIT_FOR_CROSSOVER
   OR GVL_Vacuum.step = E_VacuumStep.WAIT_FOR_BASE_PRESSURE THEN
    GVL_HMI.Sts.chamberState := E_ChamberState.PUMPING;
ELSIF GVL_Vacuum.step = E_VacuumStep.CLOSE_ROUGHING_VALVE OR GVL_Vacuum.step = E_VacuumStep.WAIT_FOR_ATMOSPHERE
   OR GVL_Vacuum.step = E_VacuumStep.OVERVENT THEN
    GVL_HMI.Sts.chamberState := E_ChamberState.VENTING;
ELSIF GVL_HMI.Sts.mfcOn[1] OR GVL_HMI.Sts.mfcOn[2] OR GVL_HMI.Sts.mfcOn[3] OR GVL_HMI.Sts.mfcOn[4] THEN
    GVL_HMI.Sts.chamberState := E_ChamberState.PROCESS;
ELSIF GVL_Vacuum.atBasePressure THEN
    GVL_HMI.Sts.chamberState := E_ChamberState.AT_BASE;
ELSE
    GVL_HMI.Sts.chamberState := E_ChamberState.UNKNOWN;
END_IF
END_PROGRAM
