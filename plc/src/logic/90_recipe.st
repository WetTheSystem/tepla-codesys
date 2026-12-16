// Recipe executor: runs the locked recipe (GVL_Unit.runningRecipe) step by step while the unit is
// in EXECUTE, and after the steps (COMPLETING) or after Stop (STOPPING) it purges, pumps back to
// base pressure, and vents only if GVL_Unit.ventWhenDone (the recipe's ventAfterRun, or Stop and Vent).
// It drives the equipment modules only through their GVL_xxx.command and setpoints.
// Fixes from the old processControl: reads the locked copy, never the editable recipe; the step
// number is checked against the array size before it is used; every wait has a timeout.

{attribute 'qualified_only'}
{attribute 'strict'}
TYPE E_RecipeStep :
(
    NOT_RUNNING          := 0,   // no recipe running
    PUMP_DOWN            := 10,  // pumping the chamber to base pressure
    FIND_NEXT_STEP       := 20,  // move to the next enabled recipe step (or finish)
    START_GAS            := 30,  // gas on at the step's flows and pressure control at its setpoint; wait until both are stable
    START_POWER          := 40,  // microwave on at the step's power; wait until stable
    PROCESS              := 50,  // etching until the step's end condition (time or endpoint)
    OVERETCH             := 60,  // extra etch time after the endpoint
    END_STEP             := 70,  // microwave off; on to the next step
    ALL_STEPS_DONE       := 75,  // every step has run; waiting for the unit to start the shutdown
    PURGE                := 80,  // gas and power off, throttle open, pumping out for purgeTime_s
    PUMP_TO_BASE         := 82,  // pumping the chamber back to base pressure (always, after every run or Stop)
    VENT                 := 85,  // venting to atmosphere (only if ventWhenDone)
    SHUTDOWN_DONE        := 90   // shutdown finished: at base pressure, or vented
) INT;
END_TYPE

{attribute 'qualified_only'}
VAR_GLOBAL
    step              : E_RecipeStep;  // what the recipe executor is doing
    stepNumber        : INT;           // recipe step running now (1-10, 0 = none)
    processElapsed_s  : REAL;          // etch time so far in this step (paused while held)
    // Faults (alarms in Alarms_PRG). Cleared by alarm Reset or the next run.
    pressureNotReached : BOOL;         // gas and pressure were not stable within the step's pressure alarm delay
    endpointNotFound   : BOOL;         // an endpoint step ended on its longest allowed time instead
END_VAR
// object: GVL_Recipe

// Endpoint detection for one recipe step. Call every scan while the step is etching.
// Rockwell analogy: like the old EPD rungs, but in one block with one output: reached.
FUNCTION_BLOCK Endpoint_FB
VAR_INPUT
    run         : BOOL;        // TRUE while the step is etching (FALSE resets everything)
    mode        : E_EndMode;   // TIME_ONLY, EPD_SLOPE, EPD_ABS or EPD_REL
    signal      : REAL;        // endpoint detector reading
    delay_s     : REAL;        // ignore the signal for this long after plasma is stable
    level       : REAL;        // EPD_ABS: end when the signal reaches this
    slope_pctPer10s : REAL;    // EPD_SLOPE: end when the signal changes less than this % in 10 s
    change_pct  : REAL;        // EPD_REL: end when the signal has changed this % from the baseline
END_VAR
VAR_OUTPUT
    reached     : BOOL;        // the end condition is met
    baseline    : REAL;        // signal when the delay ended (start of endpoint watching)
    slope_pct   : REAL;        // change over the last 10 s, % of the reading 10 s ago
END_VAR
VAR
    delayTimer  : TON;         // the endpoint delay
    sampleTimer : TON;         // takes a sample every 10 s for the slope
    lastSample  : REAL;        // signal at the previous 10 s sample
    haveSample  : BOOL;        // a first sample has been taken
    delayWasDone : BOOL;       // delay finished on an earlier scan (baseline taken)
END_VAR

IF NOT run THEN
    reached := FALSE;
    haveSample := FALSE;
    delayWasDone := FALSE;
    slope_pct := 0;
END_IF
delayTimer(IN := run, PT := SecondsToTime(delay_s));

// Take the baseline once, when the delay ends
IF delayTimer.Q AND NOT delayWasDone THEN
    baseline := signal;
    lastSample := signal;
    delayWasDone := TRUE;
END_IF

// Slope: compare with the reading 10 s ago
sampleTimer(IN := delayTimer.Q AND NOT sampleTimer.Q, PT := T#10S);
IF sampleTimer.Q THEN
    IF ABS(lastSample) > 0.001 THEN
        slope_pct := ABS(signal - lastSample) / ABS(lastSample) * 100.0;
    ELSE
        slope_pct := 100.0;  // no usable reading 10 s ago: treat as still changing
    END_IF
    lastSample := signal;
    haveSample := TRUE;
END_IF

IF delayTimer.Q THEN
    CASE mode OF
        E_EndMode.EPD_SLOPE:
            // Signal has flattened out
            reached := haveSample AND slope_pct < slope_pctPer10s;
        E_EndMode.EPD_ABS:
            // Signal has reached the level, from whichever side it started
            IF baseline < level THEN
                reached := signal >= level;
            ELSE
                reached := signal <= level;
            END_IF
        E_EndMode.EPD_REL:
            // Signal has moved change_pct away from where it started
            IF ABS(baseline) > 0.001 THEN
                reached := ABS(signal - baseline) / ABS(baseline) * 100.0 >= change_pct;
            END_IF
    ELSE
        reached := FALSE;  // TIME_ONLY: the recipe executor ends the step on time
    END_CASE
END_IF
END_FUNCTION_BLOCK

PROGRAM RecipeExec_PRG
VAR
    stepTimer      : TON;             // time in the current executor step
    entering       : BOOL;            // TRUE on the first scan of a new executor step
    lastStep       : E_RecipeStep;    // executor step on the previous scan
    endpoint       : Endpoint_FB;     // endpoint detection for the running step
    runTimer       : TON;             // time since Start
    now_ms         : TIME;            // PLC clock this scan
    last_ms        : TIME;            // PLC clock on the previous scan
    scanTime_s     : REAL;            // time since the previous scan, seconds
    resumeTo       : E_RecipeStep;    // after Unhold: the step to go back to once gas and power are back
    resuming       : BOOL;            // gas and power are being restored after Unhold
    rs             : ST_RecipeStep;   // copy of the running step (short name for reading the code)
    n              : INT;             // step number in loops
    enabledSteps   : INT;             // how many steps the recipe has enabled
    stepTimeLimit_s : REAL;           // time mode: step length; endpoint modes: longest allowed time
END_VAR

now_ms := TIME();
scanTime_s := TimeToSeconds(now_ms - last_ms);
last_ms := now_ms;

// The running step, if the step number is valid (protects against reading past step 10)
IF GVL_Recipe.stepNumber >= 1 AND GVL_Recipe.stepNumber <= GVL_Const.MAX_STEPS THEN
    rs := GVL_Unit.runningRecipe.steps[GVL_Recipe.stepNumber];
END_IF

// ---------- follow the unit state ----------
CASE GVL_Unit.state OF
E_UnitState.EXECUTE:
    IF GVL_Recipe.step = E_RecipeStep.NOT_RUNNING AND NOT GVL_Unit.allStepsDone THEN
        GVL_Recipe.stepNumber := 0;
        GVL_Recipe.pressureNotReached := FALSE;
        GVL_Recipe.endpointNotFound := FALSE;
        GVL_Recipe.step := E_RecipeStep.PUMP_DOWN;
    END_IF
E_UnitState.HOLDING, E_UnitState.HELD:
    // Gas and microwave turn themselves off on Hold; open the throttle and remember where we were
    IF GVL_Recipe.step >= E_RecipeStep.START_GAS AND GVL_Recipe.step <= E_RecipeStep.OVERETCH THEN
        IF NOT resuming THEN   // held again while resuming: keep the step we were going back to
            resumeTo := GVL_Recipe.step;
            IF resumeTo = E_RecipeStep.START_GAS OR resumeTo = E_RecipeStep.START_POWER THEN
                resumeTo := E_RecipeStep.PROCESS;
            END_IF
        END_IF
        GVL_Recipe.step := E_RecipeStep.END_STEP;  // parked; END_STEP does nothing while held
        resuming := TRUE;
    END_IF
E_UnitState.UNHOLDING:
    // Bring gas and power back for the same step, then return to resumeTo
    IF resuming AND GVL_Recipe.step = E_RecipeStep.END_STEP THEN
        GVL_Unit.resumeDone := FALSE;
        GVL_Recipe.step := E_RecipeStep.START_GAS;
    ELSIF NOT resuming THEN
        GVL_Unit.resumeDone := TRUE;       // held outside a step (pumpdown): nothing to restore
    END_IF
E_UnitState.STOPPING, E_UnitState.COMPLETING:
    IF GVL_Recipe.step < E_RecipeStep.PURGE THEN
        GVL_Recipe.step := E_RecipeStep.PURGE;
    END_IF
E_UnitState.ABORTING, E_UnitState.ABORTED, E_UnitState.STOPPED, E_UnitState.IDLE, E_UnitState.CLEARING,
E_UnitState.RESETTING:
    // Not running (modules make themselves safe on Abort)
    GVL_Recipe.step := E_RecipeStep.NOT_RUNNING;
    GVL_Recipe.stepNumber := 0;
    resuming := FALSE;
END_CASE

// ---------- time in step ----------
entering := GVL_Recipe.step <> lastStep;
IF entering THEN
    stepTimer(IN := FALSE);
    lastStep := GVL_Recipe.step;
END_IF
stepTimer(IN := TRUE, PT := T#24H);

// ---------- the steps ----------
CASE GVL_Recipe.step OF

E_RecipeStep.NOT_RUNNING:
    // Nothing to do

E_RecipeStep.PUMP_DOWN:
    // Pump to base pressure (the vacuum module has its own timeouts and alarms)
    GVL_HMI.Sts.statusText := 'Pumping down to base pressure';
    GVL_HMI.Sts.stepPhase := E_StepPhase.PUMPDOWN;
    IF entering AND NOT GVL_Vacuum.atBasePressure THEN
        GVL_Vacuum.command := E_VacuumCommand.PUMPDOWN;
    END_IF
    IF GVL_Vacuum.atBasePressure THEN
        GVL_Recipe.step := E_RecipeStep.FIND_NEXT_STEP;
    END_IF

E_RecipeStep.FIND_NEXT_STEP:
    // Next enabled step after the current one; past step 10 means the recipe is finished
    n := GVL_Recipe.stepNumber + 1;
    WHILE n <= GVL_Const.MAX_STEPS AND NOT GVL_Unit.runningRecipe.steps[MIN(n, GVL_Const.MAX_STEPS)].enabled DO
        n := n + 1;
    END_WHILE
    IF n <= GVL_Const.MAX_STEPS THEN
        GVL_Recipe.stepNumber := n;
        GVL_Recipe.processElapsed_s := 0;
        GVL_Recipe.step := E_RecipeStep.START_GAS;
    ELSE
        GVL_Recipe.step := E_RecipeStep.ALL_STEPS_DONE;
    END_IF

E_RecipeStep.START_GAS:
    // Gas at the step's flows and pressure control at its setpoint; both must be stable
    GVL_HMI.Sts.statusText := 'Gas on: waiting for flow and pressure to settle';
    GVL_HMI.Sts.stepPhase := E_StepPhase.GAS_STAB;
    IF entering THEN
        FOR n := 1 TO 4 DO
            GVL_Gas.setpoint_sccm[n] := rs.mfcSp_sccm[n];
        END_FOR
        GVL_Gas.command := E_GasCommand.FLOW;
        GVL_Pressure.setpoint_mbar := rs.pressureSp_mbar;
        GVL_Pressure.command := E_PressureCommand.CONTROL;
    END_IF
    IF GVL_Gas.flowStable AND GVL_Pressure.atSetpoint AND stepTimer.ET > T#500MS THEN
        GVL_Recipe.step := E_RecipeStep.START_POWER;
    ELSIF stepTimer.ET > SecondsToTime(rs.pressureAlarmDelay_s) THEN
        GVL_Recipe.pressureNotReached := TRUE;   // HOLD alarm: the unit pauses the run
    END_IF

E_RecipeStep.START_POWER:
    // Microwave on at the step's power (gas-only steps skip this)
    GVL_HMI.Sts.statusText := 'Microwave on: waiting for power to settle';
    GVL_HMI.Sts.stepPhase := E_StepPhase.POWER_STAB;
    IF NOT rs.powerEnabled THEN
        IF resuming THEN
            GVL_Recipe.step := resumeTo;
        ELSE
            GVL_Recipe.step := E_RecipeStep.PROCESS;
        END_IF
    ELSE
        IF entering THEN
            GVL_Microwave.power_W := rs.powerSp_W;
            GVL_Microwave.command := E_MicrowaveCommand.ON;
        END_IF
        IF GVL_Microwave.powerStable THEN
            IF resuming THEN
                GVL_Recipe.step := resumeTo;      // back to where the Hold interrupted
            ELSE
                GVL_Recipe.step := E_RecipeStep.PROCESS;
            END_IF
        END_IF
        // the microwave module has its own start-up timeout and alarm
    END_IF
    IF resuming AND GVL_Recipe.step <> E_RecipeStep.START_POWER THEN
        resuming := FALSE;
        GVL_Unit.resumeDone := TRUE;
    END_IF

E_RecipeStep.PROCESS:
    // Etch until the end condition; etch time counts only here (it pauses while held)
    GVL_HMI.Sts.stepPhase := E_StepPhase.PROCESS;
    GVL_Recipe.processElapsed_s := GVL_Recipe.processElapsed_s + scanTime_s;
    IF rs.endMode = E_EndMode.TIME_ONLY THEN
        GVL_HMI.Sts.statusText := 'Etching (timed)';
        IF GVL_Recipe.processElapsed_s >= rs.processTime_s OR GVL_Buttons.pressed.skipStep THEN
            GVL_Recipe.step := E_RecipeStep.END_STEP;    // timed steps have no overetch
        END_IF
    ELSE
        GVL_HMI.Sts.statusText := 'Etching: watching for endpoint';
        IF endpoint.reached OR GVL_Buttons.pressed.skipStep THEN
            GVL_Recipe.processElapsed_s := 0;
            GVL_Recipe.step := E_RecipeStep.OVERETCH;
        ELSIF GVL_Recipe.processElapsed_s >= rs.processTime_s THEN
            GVL_Recipe.endpointNotFound := TRUE;         // warning only; the step ends on its longest time
            GVL_Recipe.step := E_RecipeStep.END_STEP;
        END_IF
    END_IF

E_RecipeStep.OVERETCH:
    // Extra etch time after the endpoint
    GVL_HMI.Sts.statusText := 'Overetch';
    GVL_HMI.Sts.stepPhase := E_StepPhase.OVERETCH;
    GVL_Recipe.processElapsed_s := GVL_Recipe.processElapsed_s + scanTime_s;
    IF GVL_Recipe.processElapsed_s >= rs.overetch_s OR GVL_Buttons.pressed.skipStep THEN
        GVL_Recipe.step := E_RecipeStep.END_STEP;
    END_IF

E_RecipeStep.END_STEP:
    // Microwave off; gas stays on for the next step (Gas module restarts it at the new flows)
    IF GVL_Unit.state = E_UnitState.EXECUTE THEN
        IF entering THEN
            GVL_Microwave.command := E_MicrowaveCommand.OFF;
        END_IF
        IF GVL_Microwave.step = E_MicrowaveStep.IDLE THEN
            GVL_Recipe.step := E_RecipeStep.FIND_NEXT_STEP;
        END_IF
    END_IF

E_RecipeStep.ALL_STEPS_DONE:
    // Tell the unit; it moves to COMPLETING, which starts the purge
    GVL_Unit.allStepsDone := TRUE;

E_RecipeStep.PURGE:
    // Gas and power off, throttle open, pump out for purgeTime_s
    GVL_HMI.Sts.statusText := 'Purging: gas off, pumping out';
    GVL_HMI.Sts.stepPhase := E_StepPhase.PURGE;
    IF entering THEN
        GVL_Microwave.command := E_MicrowaveCommand.OFF;
        GVL_Gas.command := E_GasCommand.OFF;
        GVL_Pressure.command := E_PressureCommand.OPEN;
    END_IF
    IF stepTimer.ET >= SecondsToTime(GVL_Persist.settings.purgeTime_s) AND GVL_Gas.step = E_GasStep.IDLE THEN
        GVL_Recipe.step := E_RecipeStep.PUMP_TO_BASE;
    END_IF

E_RecipeStep.PUMP_TO_BASE:
    // Pump back down to base pressure (the vacuum module has its own timeouts and alarms)
    GVL_HMI.Sts.statusText := 'Pumping back to base pressure';
    GVL_HMI.Sts.stepPhase := E_StepPhase.PUMPDOWN;
    IF entering THEN
        GVL_Vacuum.command := E_VacuumCommand.PUMPDOWN;
    ELSIF GVL_Vacuum.atBasePressure THEN
        IF GVL_Unit.ventWhenDone THEN
            GVL_Recipe.step := E_RecipeStep.VENT;
        ELSE
            GVL_Recipe.step := E_RecipeStep.SHUTDOWN_DONE;   // stays under vacuum, roughing valve open
        END_IF
    END_IF

E_RecipeStep.VENT:
    // Vent to atmosphere (the vacuum module has its own timeout and alarm)
    GVL_HMI.Sts.statusText := 'Venting to atmosphere';
    GVL_HMI.Sts.stepPhase := E_StepPhase.VENT;
    IF entering THEN
        GVL_Vacuum.command := E_VacuumCommand.VENT;
    END_IF
    IF GVL_Vacuum.atAtmosphere THEN
        GVL_Recipe.step := E_RecipeStep.SHUTDOWN_DONE;
    END_IF

E_RecipeStep.SHUTDOWN_DONE:
    // Tell the unit; it moves to COMPLETE or STOPPED
    GVL_Unit.shutdownDone := TRUE;
    GVL_HMI.Sts.stepPhase := E_StepPhase.NONE;
END_CASE

// Endpoint watching runs only while etching an endpoint step
endpoint(run := GVL_Recipe.step = E_RecipeStep.PROCESS AND rs.endMode <> E_EndMode.TIME_ONLY,
         mode := rs.endMode, signal := GVL.model.epd_signal.VALUE, delay_s := rs.endpointDelay_s,
         level := rs.endpointLevel, slope_pctPer10s := rs.endpointSlope_pctPer10s,
         change_pct := rs.endpointChange_pct);

// Alarm Reset clears the recipe warnings
IF GVL_Buttons.pressed.alarmReset OR GVL_Buttons.pressed.reset THEN
    GVL_Recipe.pressureNotReached := FALSE;
    GVL_Recipe.endpointNotFound := FALSE;
END_IF

// ---------- recipe progress for the HMI ----------
enabledSteps := 0;
FOR n := 1 TO GVL_Const.MAX_STEPS DO
    IF GVL_Unit.runningRecipe.steps[n].enabled THEN
        enabledSteps := enabledSteps + 1;
    END_IF
END_FOR
runTimer(IN := GVL_Recipe.step <> E_RecipeStep.NOT_RUNNING, PT := T#24H);
GVL_HMI.Sts.recipeName := GVL_Unit.runningRecipe.name;
GVL_HMI.Sts.stepNumber := GVL_Recipe.stepNumber;
GVL_HMI.Sts.stepCount := enabledSteps;
GVL_HMI.Sts.stepElapsed_s := GVL_Recipe.processElapsed_s;
GVL_HMI.Sts.runElapsed_s := TimeToSeconds(runTimer.ET);
IF GVL_Recipe.step = E_RecipeStep.PROCESS AND rs.endMode = E_EndMode.TIME_ONLY THEN
    GVL_HMI.Sts.stepRemaining_s := MAX(rs.processTime_s - GVL_Recipe.processElapsed_s, 0);
ELSIF GVL_Recipe.step = E_RecipeStep.OVERETCH THEN
    GVL_HMI.Sts.stepRemaining_s := MAX(rs.overetch_s - GVL_Recipe.processElapsed_s, 0);
ELSE
    GVL_HMI.Sts.stepRemaining_s := 0;
END_IF
GVL_HMI.Sts.endpointStart := endpoint.baseline;
IF GVL_Recipe.step = E_RecipeStep.NOT_RUNNING THEN
    GVL_HMI.Sts.stepPhase := E_StepPhase.NONE;
END_IF
END_PROGRAM
