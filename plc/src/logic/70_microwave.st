// Microwave equipment module: turns the generator on at a power setpoint and checks it.
// Fixes the old StabilizePower bug (powerOK was set when power was OUTSIDE the limits).
// Write GVL_Microwave.power_W, then GVL_Microwave.command := ON. OFF turns it off.

{attribute 'qualified_only'}
{attribute 'strict'}
TYPE E_MicrowaveCommand :
(
    NONE := 0,  // nothing asked
    ON   := 1,  // run at GVL_Microwave.power_W
    OFF  := 2   // turn the generator off
) INT;
END_TYPE

{attribute 'qualified_only'}
{attribute 'strict'}
TYPE E_MicrowaveStep :
(
    IDLE                  := 0,   // generator off
    ENABLE_GENERATOR      := 10,  // setpoint sent, enable output on (needs every interlock)
    WAIT_FOR_STABLE_POWER := 11,  // forward power must stay within the start-up band for the stabilisation time
    RUNNING               := 12,  // power stable; watched against the running tolerance
    TURN_OFF              := 20,  // enable off, setpoint zero
    FAULTED               := 90   // a check failed; generator off; see alarms
) INT;
END_TYPE

{attribute 'qualified_only'}
VAR_GLOBAL
    command      : E_MicrowaveCommand;  // write ON or OFF; Microwave_PRG clears it
    power_W      : REAL;                // power wanted
    step         : E_MicrowaveStep;     // what the microwave module is doing now
    statusText   : STRING(80);          // what the microwave module is doing, in words
    powerStable  : BOOL;                // power is on and at setpoint
    // Faults (alarms in Alarms_PRG). Cleared by the next command or by alarm Reset.
    interlockNotMade     : BOOL;        // enable output did not turn on: an interlock is missing
    powerDidNotStabilize : BOOL;        // power did not reach the start-up band in time
    powerOutOfTolerance  : BOOL;        // power drifted out of tolerance while running
END_VAR
// object: GVL_Microwave

PROGRAM Microwave_PRG
VAR
    stepTimer    : TON;                 // time in the current step
    lastStep     : E_MicrowaveStep;     // step on the previous scan
    stableTimer  : TON;                 // runs while power is inside the start-up band
    driftTimer   : TON;                 // runs while power is outside the running tolerance
    newCommand   : E_MicrowaveCommand;  // command taken this scan
    forward_W    : REAL;                // measured forward power
    stopPower    : BOOL;                // unit state says the microwave must be off
END_VAR
VAR CONSTANT
    ENABLE_TIMEOUT    : TIME := T#2S;   // enable output must turn on within this
    STABILIZE_TIMEOUT : TIME := T#20S;  // power must settle within this
END_VAR

forward_W := GVL.model.ps_feedback.VALUE;

// Microwave off on Hold, Stop and Abort
stopPower := GVL_Unit.state = E_UnitState.ABORTING OR GVL_Unit.state = E_UnitState.HOLDING
          OR GVL_Unit.state = E_UnitState.HELD OR GVL_Unit.state = E_UnitState.STOPPING;
IF stopPower AND GVL_Microwave.step <> E_MicrowaveStep.IDLE AND GVL_Microwave.step <> E_MicrowaveStep.TURN_OFF
   AND GVL_Microwave.step <> E_MicrowaveStep.FAULTED THEN
    GVL_Microwave.command := E_MicrowaveCommand.OFF;
END_IF

// ---------- take a command ----------
newCommand := GVL_Microwave.command;
GVL_Microwave.command := E_MicrowaveCommand.NONE;
IF newCommand <> E_MicrowaveCommand.NONE OR GVL_Buttons.pressed.alarmReset OR GVL_Buttons.pressed.reset THEN
    GVL_Microwave.interlockNotMade := FALSE;
    GVL_Microwave.powerDidNotStabilize := FALSE;
    GVL_Microwave.powerOutOfTolerance := FALSE;
END_IF
IF newCommand = E_MicrowaveCommand.ON THEN
    GVL_Microwave.step := E_MicrowaveStep.ENABLE_GENERATOR;
ELSIF newCommand = E_MicrowaveCommand.OFF THEN
    GVL_Microwave.step := E_MicrowaveStep.TURN_OFF;
END_IF

// ---------- time in step ----------
IF GVL_Microwave.step <> lastStep THEN
    stepTimer(IN := FALSE);
    lastStep := GVL_Microwave.step;
END_IF
stepTimer(IN := TRUE, PT := T#24H);

// ---------- the steps ----------
CASE GVL_Microwave.step OF

E_MicrowaveStep.IDLE:
    // Generator off
    GVL_Microwave.statusText := 'Microwave off';
    GVL.model.ps_enable.permissives.0 := FALSE;
    GVL.model.ps_setpt.VALUE := 0;

E_MicrowaveStep.ENABLE_GENERATOR:
    // Send the setpoint and turn the enable on; the enable only turns on if every interlock is made
    GVL_Microwave.statusText := 'Microwave: turning on';
    GVL.model.ps_setpt.VALUE := GVL_Microwave.power_W;
    GVL.model.ps_enable.permissives.0 := TRUE;
    IF GVL.model.ps_enable.ACTIVE THEN
        GVL_Microwave.step := E_MicrowaveStep.WAIT_FOR_STABLE_POWER;
    ELSIF stepTimer.ET > ENABLE_TIMEOUT THEN
        GVL_Microwave.interlockNotMade := TRUE;
        GVL_Microwave.step := E_MicrowaveStep.FAULTED;
    END_IF

E_MicrowaveStep.WAIT_FOR_STABLE_POWER:
    // Power must stay inside the start-up band (powerStab_pct) for powerStabTime_s
    GVL_Microwave.statusText := 'Microwave: waiting for power to settle';
    GVL.model.ps_setpt.VALUE := GVL_Microwave.power_W;
    GVL.model.ps_enable.permissives.0 := TRUE;
    IF stableTimer.Q THEN
        GVL_Microwave.step := E_MicrowaveStep.RUNNING;
    ELSIF stepTimer.ET > STABILIZE_TIMEOUT THEN
        GVL_Microwave.powerDidNotStabilize := TRUE;
        GVL_Microwave.step := E_MicrowaveStep.FAULTED;
    END_IF

E_MicrowaveStep.RUNNING:
    // Power stable; out of tolerance (powerAlarm_pct) for powerAlarmDelay_s is a fault
    GVL_Microwave.statusText := 'Microwave on at setpoint';
    GVL.model.ps_setpt.VALUE := GVL_Microwave.power_W;
    GVL.model.ps_enable.permissives.0 := TRUE;
    IF driftTimer.Q AND NOT (GVL_HMI.Manual.ignoreTolerances AND GVL_Unit.mode <> E_UnitMode.AUTO) THEN
        GVL_Microwave.powerOutOfTolerance := TRUE;
        GVL_Microwave.step := E_MicrowaveStep.FAULTED;
    END_IF

E_MicrowaveStep.TURN_OFF:
    // Enable off and setpoint zero
    GVL_Microwave.statusText := 'Microwave: turning off';
    GVL.model.ps_enable.permissives.0 := FALSE;
    GVL.model.ps_setpt.VALUE := 0;
    IF NOT GVL.model.ps_enable.ACTIVE THEN
        GVL_Microwave.step := E_MicrowaveStep.IDLE;
    END_IF

E_MicrowaveStep.FAULTED:
    // A check failed: generator off. Send ON or OFF to retry
    GVL_Microwave.statusText := 'Microwave fault: see alarms';
    GVL.model.ps_enable.permissives.0 := FALSE;
    GVL.model.ps_setpt.VALUE := 0;

ELSE
    GVL_Microwave.step := E_MicrowaveStep.FAULTED;
END_CASE

// Start-up band timer: counts while waiting and power is inside powerStab_pct
stableTimer(IN := GVL_Microwave.step = E_MicrowaveStep.WAIT_FOR_STABLE_POWER
                  AND IsWithinTolerance(GVL_Microwave.power_W, forward_W, GVL_Persist.settings.powerStab_pct),
            PT := SecondsToTime(GVL_Persist.settings.powerStabTime_s));
// Drift timer: counts while running and power is outside powerAlarm_pct
driftTimer(IN := GVL_Microwave.step = E_MicrowaveStep.RUNNING
                 AND NOT IsWithinTolerance(GVL_Microwave.power_W, forward_W, GVL_Persist.settings.powerAlarm_pct),
           PT := SecondsToTime(GVL_Persist.settings.powerAlarmDelay_s));
GVL_Microwave.powerStable := GVL_Microwave.step = E_MicrowaveStep.RUNNING;
END_PROGRAM
