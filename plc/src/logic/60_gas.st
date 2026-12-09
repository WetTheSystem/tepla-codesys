// Gas equipment module: opens MFC 1-4 at the setpoints asked for and waits for stable flow.
// It is the only code that requests the gas valves (mfcNN.enabled.permissives.0) in Auto.
// Write the setpoints in GVL_Gas.setpoint_sccm, then GVL_Gas.command := FLOW. OFF closes all gas.

{attribute 'qualified_only'}
{attribute 'strict'}
TYPE E_GasCommand :
(
    NONE := 0,  // nothing asked
    FLOW := 1,  // flow the setpoints in GVL_Gas.setpoint_sccm
    OFF  := 2   // close all gas
) INT;
END_TYPE

{attribute 'qualified_only'}
{attribute 'strict'}
TYPE E_GasStep :
(
    IDLE                  := 0,   // all gas off
    OPEN_GAS_VALVES       := 10,  // setpoints sent, gas valves opening
    WAIT_FOR_STABLE_FLOW  := 11,  // every MFC in use must read within tolerance for the stabilisation time
    FLOWING               := 12,  // flows are stable
    CLOSE_GAS_VALVES      := 20,  // setpoints to zero, gas valves closing
    FAULTED               := 90   // a step timed out; all gas off; see statusText and alarms
) INT;
END_TYPE

{attribute 'qualified_only'}
VAR_GLOBAL
    command        : E_GasCommand;          // write FLOW or OFF; Gas_PRG clears it
    setpoint_sccm  : ARRAY[1..4] OF REAL;   // flow wanted on MFC 1-4 (0 = that gas stays off)
    step           : E_GasStep;             // what the gas module is doing now
    statusText     : STRING(80);            // what the gas module is doing, in words
    flowStable     : BOOL;                  // every MFC in use is at its setpoint
    // Faults (alarms in Alarms_PRG). Cleared by the next command or by alarm Reset.
    valvesDidNotOpen : BOOL;                // a gas valve did not turn on (check interlocks)
    flowNotStable    : BOOL;                // flow did not settle within the time allowed
END_VAR
// object: GVL_Gas

PROGRAM Gas_PRG
VAR
    stepTimer    : TON;           // time in the current step
    lastStep     : E_GasStep;     // step on the previous scan
    stableTimer  : TON;           // runs while every flow is within tolerance
    newCommand   : E_GasCommand;  // command taken this scan
    wanted       : ARRAY[1..4] OF BOOL;  // MFC 1-4 has a setpoint above 0
    valvesOpen   : BOOL;          // every wanted MFC reports its gas valve on
    flowsInBand  : BOOL;          // every wanted MFC reads within tolerance
    mfc          : INT;           // MFC number 1-4 in loops
    stopGas      : BOOL;          // unit state says gas must be off
END_VAR
VAR CONSTANT
    VALVE_TIMEOUT     : TIME := T#5S;   // valves must report on/off within this
    STABILIZE_TIMEOUT : TIME := T#30S;  // flows must settle within this
END_VAR

// Gas off on Hold, Stop, Abort and at the end of a recipe (the recipe executor asks again on resume)
stopGas := GVL_Unit.state = E_UnitState.ABORTING OR GVL_Unit.state = E_UnitState.HOLDING
        OR GVL_Unit.state = E_UnitState.HELD OR GVL_Unit.state = E_UnitState.STOPPING;
IF stopGas AND GVL_Gas.step <> E_GasStep.IDLE AND GVL_Gas.step <> E_GasStep.CLOSE_GAS_VALVES
   AND GVL_Gas.step <> E_GasStep.FAULTED THEN
    GVL_Gas.command := E_GasCommand.OFF;
END_IF

// ---------- take a command ----------
newCommand := GVL_Gas.command;
GVL_Gas.command := E_GasCommand.NONE;
IF newCommand <> E_GasCommand.NONE OR GVL_Buttons.pressed.alarmReset OR GVL_Buttons.pressed.reset THEN
    GVL_Gas.valvesDidNotOpen := FALSE;
    GVL_Gas.flowNotStable := FALSE;
END_IF
IF newCommand = E_GasCommand.FLOW THEN
    GVL_Gas.step := E_GasStep.OPEN_GAS_VALVES;
ELSIF newCommand = E_GasCommand.OFF THEN
    GVL_Gas.step := E_GasStep.CLOSE_GAS_VALVES;
END_IF

// ---------- facts about MFC 1-4 (identical, so a loop) ----------
FOR mfc := 1 TO 4 DO
    wanted[mfc] := GVL_Gas.setpoint_sccm[mfc] > 0;
END_FOR
valvesOpen := (GVL.model.mfc01.enabled.ACTIVE OR NOT wanted[1]) AND (GVL.model.mfc02.enabled.ACTIVE OR NOT wanted[2])
          AND (GVL.model.mfc03.enabled.ACTIVE OR NOT wanted[3]) AND (GVL.model.mfc04.enabled.ACTIVE OR NOT wanted[4]);
flowsInBand :=
    (NOT wanted[1] OR IsWithinTolerance(GVL_Gas.setpoint_sccm[1], GVL.model.mfc01.feedback.VALUE, GVL_Persist.settings.mfcAlarm_pct[1]))
AND (NOT wanted[2] OR IsWithinTolerance(GVL_Gas.setpoint_sccm[2], GVL.model.mfc02.feedback.VALUE, GVL_Persist.settings.mfcAlarm_pct[2]))
AND (NOT wanted[3] OR IsWithinTolerance(GVL_Gas.setpoint_sccm[3], GVL.model.mfc03.feedback.VALUE, GVL_Persist.settings.mfcAlarm_pct[3]))
AND (NOT wanted[4] OR IsWithinTolerance(GVL_Gas.setpoint_sccm[4], GVL.model.mfc04.feedback.VALUE, GVL_Persist.settings.mfcAlarm_pct[4]));

// ---------- time in step ----------
IF GVL_Gas.step <> lastStep THEN
    stepTimer(IN := FALSE);
    lastStep := GVL_Gas.step;
END_IF
stepTimer(IN := TRUE, PT := T#24H);

// ---------- the steps ----------
CASE GVL_Gas.step OF

E_GasStep.IDLE:
    // All gas off
    GVL_Gas.statusText := 'Gas off';
    GVL.model.mfc01.enabled.permissives.0 := FALSE;
    GVL.model.mfc02.enabled.permissives.0 := FALSE;
    GVL.model.mfc03.enabled.permissives.0 := FALSE;
    GVL.model.mfc04.enabled.permissives.0 := FALSE;

E_GasStep.OPEN_GAS_VALVES:
    // Send setpoints and open the valve of every MFC with a setpoint above 0
    GVL_Gas.statusText := 'Opening gas valves';
    GVL.model.mfc01.setpoint.VALUE := GVL_Gas.setpoint_sccm[1];
    GVL.model.mfc02.setpoint.VALUE := GVL_Gas.setpoint_sccm[2];
    GVL.model.mfc03.setpoint.VALUE := GVL_Gas.setpoint_sccm[3];
    GVL.model.mfc04.setpoint.VALUE := GVL_Gas.setpoint_sccm[4];
    GVL.model.mfc01.enabled.permissives.0 := wanted[1];
    GVL.model.mfc02.enabled.permissives.0 := wanted[2];
    GVL.model.mfc03.enabled.permissives.0 := wanted[3];
    GVL.model.mfc04.enabled.permissives.0 := wanted[4];
    IF valvesOpen THEN
        GVL_Gas.step := E_GasStep.WAIT_FOR_STABLE_FLOW;
    ELSIF stepTimer.ET > VALVE_TIMEOUT THEN
        GVL_Gas.valvesDidNotOpen := TRUE;
        GVL_Gas.step := E_GasStep.FAULTED;
    END_IF

E_GasStep.WAIT_FOR_STABLE_FLOW:
    // Every flow must stay within tolerance for the gas stabilisation time (at least 1 s)
    GVL_Gas.statusText := 'Waiting for gas flows to settle';
    IF stableTimer.Q THEN
        GVL_Gas.step := E_GasStep.FLOWING;
    ELSIF stepTimer.ET > STABILIZE_TIMEOUT THEN
        GVL_Gas.flowNotStable := TRUE;
        GVL_Gas.step := E_GasStep.FAULTED;
    END_IF

E_GasStep.FLOWING:
    // Flows stable. Out-of-tolerance during the step is caught by Thomas's mfC_fxn (mfcNN.faulted)
    GVL_Gas.statusText := 'Gas flowing at setpoint';

E_GasStep.CLOSE_GAS_VALVES:
    // Setpoints to zero and close every gas valve
    GVL_Gas.statusText := 'Closing gas valves';
    GVL.model.mfc01.enabled.permissives.0 := FALSE;
    GVL.model.mfc02.enabled.permissives.0 := FALSE;
    GVL.model.mfc03.enabled.permissives.0 := FALSE;
    GVL.model.mfc04.enabled.permissives.0 := FALSE;
    IF NOT GVL.model.mfc01.enabled.ACTIVE AND NOT GVL.model.mfc02.enabled.ACTIVE
       AND NOT GVL.model.mfc03.enabled.ACTIVE AND NOT GVL.model.mfc04.enabled.ACTIVE THEN
        GVL_Gas.step := E_GasStep.IDLE;
    ELSIF stepTimer.ET > VALVE_TIMEOUT THEN
        GVL_Gas.valvesDidNotOpen := TRUE;  // reported as a gas valve fault
        GVL_Gas.step := E_GasStep.FAULTED;
    END_IF

E_GasStep.FAULTED:
    // Something timed out: all gas requests off. Send FLOW or OFF to retry
    GVL_Gas.statusText := 'Gas fault: see alarms';
    GVL.model.mfc01.enabled.permissives.0 := FALSE;
    GVL.model.mfc02.enabled.permissives.0 := FALSE;
    GVL.model.mfc03.enabled.permissives.0 := FALSE;
    GVL.model.mfc04.enabled.permissives.0 := FALSE;

ELSE
    GVL_Gas.step := E_GasStep.FAULTED;
END_CASE

// Stabilisation timer: only counts while waiting and every flow is in band
stableTimer(IN := GVL_Gas.step = E_GasStep.WAIT_FOR_STABLE_FLOW AND flowsInBand,
            PT := SecondsToTime(MAX(GVL_Persist.settings.gasStabTime_s, 1.0)));
GVL_Gas.flowStable := GVL_Gas.step = E_GasStep.FLOWING;
END_PROGRAM
