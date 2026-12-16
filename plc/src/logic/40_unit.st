// Unit control: the machine's state (PackML-lite) and mode.
// Rockwell analogy: one sequencer for the whole machine. The equipment modules and the recipe
// executor do not get commands one by one; they read GVL_Unit.state and act on it
// (EXECUTE = run, HOLDING/HELD = RF and gas off, STOPPING/COMPLETING = purge, pump to base, vent if asked,
// ABORTING = everything off now).

TYPE ST_StartBlockers :
STRUCT
    notAutoMode     : BOOL;  // bit 0: machine is in Manual or Maintenance, not Auto
    notIdle         : BOOL;  // bit 1: machine is not in Idle (Reset first)
    alarmOnList     : BOOL;  // bit 2: an alarm that blocks Start is on the list (see Alarms)
    safetyRelayOpen : BOOL;  // bit 3: E-stop pressed or safety relay open
    doorNotClosed   : BOOL;  // bit 4: door closed switch not made
    noValidRecipe   : BOOL;  // bit 5: selected recipe number is wrong or has no enabled step
END_STRUCT
END_TYPE

{attribute 'qualified_only'}
VAR_GLOBAL
    state            : E_UnitState := E_UnitState.UNDEFINED;  // machine state; modules act on this
    mode             : E_UnitMode := E_UnitMode.AUTO;         // Auto, Manual or Maintenance
    blockers         : ST_StartBlockers;  // why Start is refused right now (all FALSE = can start)
    runningRecipe    : ST_Recipe;         // locked copy of the recipe taken at Start; edits do not change it
    runningRecipeNumber : INT;            // recipe number the locked copy came from
    // Feedback from the recipe executor (PR 5). Each is TRUE when that part is finished.
    allStepsDone     : BOOL;  // every enabled recipe step has run
    shutdownDone     : BOOL;  // purge, pump to base and (if asked) vent after the steps or Stop are finished
    ventWhenDone     : BOOL;  // vent after the shutdown: the recipe's ventAfterRun, or Stop and Vent
    resumeDone       : BOOL;  // after Unhold: gas and power are back and stable
END_VAR
// object: GVL_Unit

// The machine state machine. One CASE state per line of the PackML diagram.
PROGRAM Unit_PRG
VAR
    stateTimer     : TON;          // time in the current state (used for timeouts)
    lastState      : E_UnitState;  // state on the previous scan, to restart stateTimer
    timedOut       : BOOL;         // the current state has run past its timeout
    rfAndGasOff    : BOOL;         // microwave off and every gas valve closed
    selectedRecipeOk : BOOL;       // selected recipe is 1-20 and passes RecipeIsValid
    recipeProblem  : STRING(80);   // why the selected recipe can not run ('' = it can)
    selected       : INT;          // recipe number Start will run
END_VAR
VAR CONSTANT
    RESET_TIMEOUT    : TIME := T#10S;   // alarms must clear within this after Reset
    SAFE_TIMEOUT     : TIME := T#5S;    // RF and gas must be off within this (Hold, Abort)
    ABORT_MIN_TIME   : TIME := T#500MS; // ABORTING lasts at least this long, so every module sees it
    STOP_TIMEOUT     : TIME := T#15M;   // purge + vent after Stop must finish within this
    RESUME_TIMEOUT   : TIME := T#2M;    // gas and power must be back within this after Unhold
END_VAR

// ---------- facts used by several states ----------

rfAndGasOff := NOT GVL.model.ps_enable.ACTIVE
           AND NOT GVL.model.mfc01.enabled.ACTIVE AND NOT GVL.model.mfc02.enabled.ACTIVE
           AND NOT GVL.model.mfc03.enabled.ACTIVE AND NOT GVL.model.mfc04.enabled.ACTIVE;

// Selected recipe must be 1-20 and pass the same check as the recipe screen's Save
selected := GVL_Persist.selectedRecipe;
selectedRecipeOk := FALSE;
recipeProblem := 'No recipe selected';
IF selected >= 1 AND selected <= GVL_Const.MAX_RECIPES THEN
    selectedRecipeOk := RecipeIsValid(recipe := GVL_Persist.recipes[selected], settings := GVL_Persist.settings,
                                   problem => recipeProblem);
END_IF

// ---------- mode: only changes when nothing is running ----------

IF GVL_HMI.Cmd.modeRequest <> E_UnitMode.NONE AND GVL_HMI.Cmd.modeRequest <> GVL_Unit.mode THEN
    IF GVL_Unit.state = E_UnitState.STOPPED OR GVL_Unit.state = E_UnitState.IDLE
       OR GVL_Unit.state = E_UnitState.ABORTED OR GVL_Unit.state = E_UnitState.COMPLETE THEN
        GVL_Unit.mode := GVL_HMI.Cmd.modeRequest;
    END_IF
END_IF

// ---------- abort: from any state, on the Abort button or an ABORT alarm ----------

IF (GVL_Buttons.pressed.abort OR GVL_Alarms.summary.abortActive)
   AND GVL_Unit.state <> E_UnitState.ABORTING AND GVL_Unit.state <> E_UnitState.ABORTED
   AND GVL_Unit.state <> E_UnitState.CLEARING THEN
    GVL_Unit.state := E_UnitState.ABORTING;
END_IF

// ---------- time in state ----------

IF GVL_Unit.state <> lastState THEN
    stateTimer(IN := FALSE);  // new state: restart the timer
    lastState := GVL_Unit.state;
END_IF
stateTimer(IN := TRUE, PT := T#24H);

// ---------- the states ----------

CASE GVL_Unit.state OF

E_UnitState.UNDEFINED:
    // PLC just started: begin in Stopped
    GVL_HMI.Sts.statusText := 'Starting up';
    GVL_Unit.state := E_UnitState.STOPPED;

E_UnitState.STOPPED:
    // Waiting for Reset
    GVL_HMI.Sts.statusText := 'Stopped. Press Reset to get ready.';
    IF GVL_Buttons.pressed.reset THEN
        GVL_Unit.state := E_UnitState.RESETTING;
    END_IF

E_UnitState.RESETTING:
    // Alarm reset was sent with the Reset button; wait for the alarm list to clear
    GVL_HMI.Sts.statusText := 'Resetting: waiting for alarms to clear';
    timedOut := stateTimer.ET > RESET_TIMEOUT;
    IF NOT GVL_Alarms.summary.holdActive AND NOT GVL_Alarms.summary.abortActive THEN
        GVL_Unit.state := E_UnitState.IDLE;
    ELSIF timedOut THEN
        GVL_Unit.state := E_UnitState.STOPPED;  // an alarm is still there; see the Alarms screen
    END_IF

E_UnitState.IDLE:
    // Ready: waiting for Start
    IF GVL_HMI.Sts.canStart THEN
        GVL_HMI.Sts.statusText := 'Idle. Ready to start.';
    ELSE
        GVL_HMI.Sts.statusText := 'Idle. Start is blocked: see start conditions.';
    END_IF
    IF GVL_Buttons.pressed.start AND GVL_HMI.Sts.canStart THEN
        GVL_Unit.state := E_UnitState.STARTING;
    END_IF

E_UnitState.STARTING:
    // Lock a copy of the selected recipe, so edits on the HMI cannot change the run
    GVL_HMI.Sts.statusText := 'Starting: loading recipe';
    GVL_Unit.runningRecipe := GVL_Persist.recipes[selected];
    GVL_Unit.runningRecipeNumber := selected;
    GVL_Unit.allStepsDone := FALSE;
    GVL_Unit.shutdownDone := FALSE;
    GVL_Unit.resumeDone := FALSE;
    GVL_Unit.state := E_UnitState.EXECUTE;

E_UnitState.EXECUTE:
    // Recipe executor runs the steps; its statusText says what it is doing
    IF GVL_Buttons.pressed.stop OR GVL_Buttons.pressed.stopAndVent THEN
        GVL_Unit.ventWhenDone := GVL_Buttons.pressed.stopAndVent;
        GVL_Unit.state := E_UnitState.STOPPING;
    ELSIF GVL_Buttons.pressed.hold OR GVL_Alarms.summary.holdActive THEN
        GVL_Unit.state := E_UnitState.HOLDING;
    ELSIF GVL_Unit.allStepsDone THEN
        GVL_Unit.ventWhenDone := GVL_Unit.runningRecipe.ventAfterRun;
        GVL_Unit.state := E_UnitState.COMPLETING;
    END_IF

E_UnitState.HOLDING:
    // Pausing: modules turn RF and gas off; wait until they are off
    GVL_HMI.Sts.statusText := 'Holding: turning microwave and gas off';
    timedOut := stateTimer.ET > SAFE_TIMEOUT;
    IF rfAndGasOff THEN
        GVL_Unit.state := E_UnitState.HELD;
    ELSIF timedOut THEN
        GVL_Unit.state := E_UnitState.ABORTING;  // outputs did not turn off: abort to be safe
    END_IF

E_UnitState.HELD:
    // Paused: waiting for Unhold (only once no HOLD alarm is on the list) or Stop
    IF GVL_Alarms.summary.holdActive THEN
        GVL_HMI.Sts.statusText := 'Held by an alarm. Fix it, press Reset, then Continue.';
    ELSE
        GVL_HMI.Sts.statusText := 'Held. Press Continue to resume or Stop to end.';
    END_IF
    IF GVL_Buttons.pressed.stop OR GVL_Buttons.pressed.stopAndVent THEN
        GVL_Unit.ventWhenDone := GVL_Buttons.pressed.stopAndVent;
        GVL_Unit.state := E_UnitState.STOPPING;
    ELSIF GVL_Buttons.pressed.unhold AND NOT GVL_Alarms.summary.holdActive THEN
        GVL_Unit.resumeDone := FALSE;
        GVL_Unit.state := E_UnitState.UNHOLDING;
    END_IF

E_UnitState.UNHOLDING:
    // Resuming: recipe executor brings gas and power back, then reports resumeDone
    GVL_HMI.Sts.statusText := 'Resuming: restoring gas and power';
    timedOut := stateTimer.ET > RESUME_TIMEOUT;
    // Stop and Hold still work while resuming (the HMI shows them again as soon as held goes FALSE)
    IF GVL_Buttons.pressed.stop OR GVL_Buttons.pressed.stopAndVent THEN
        GVL_Unit.ventWhenDone := GVL_Buttons.pressed.stopAndVent;
        GVL_Unit.state := E_UnitState.STOPPING;
    ELSIF GVL_Buttons.pressed.hold OR GVL_Alarms.summary.holdActive THEN
        GVL_Unit.state := E_UnitState.HOLDING;
    ELSIF GVL_Unit.resumeDone THEN
        GVL_Unit.state := E_UnitState.EXECUTE;
    ELSIF timedOut THEN
        GVL_Unit.state := E_UnitState.HOLDING;  // could not resume: back to held
    END_IF

E_UnitState.STOPPING:
    // Operator pressed Stop: recipe executor purges, pumps to base (and vents if asked), then reports shutdownDone
    IF GVL_Unit.ventWhenDone THEN
        GVL_HMI.Sts.statusText := 'Stopping: purging, pumping to base pressure, then venting';
    ELSE
        GVL_HMI.Sts.statusText := 'Stopping: purging and pumping to base pressure';
    END_IF
    timedOut := stateTimer.ET > STOP_TIMEOUT;
    IF GVL_Unit.shutdownDone THEN
        GVL_Unit.state := E_UnitState.STOPPED;
    ELSIF timedOut THEN
        GVL_Unit.state := E_UnitState.ABORTING;
    END_IF

E_UnitState.COMPLETING:
    // All steps done: recipe executor purges, pumps to base (and vents if the recipe says so), then reports shutdownDone
    IF GVL_Unit.ventWhenDone THEN
        GVL_HMI.Sts.statusText := 'Recipe finished: purging, pumping to base pressure, then venting';
    ELSE
        GVL_HMI.Sts.statusText := 'Recipe finished: purging and pumping to base pressure';
    END_IF
    timedOut := stateTimer.ET > STOP_TIMEOUT;
    IF GVL_Unit.shutdownDone THEN
        GVL_Unit.state := E_UnitState.COMPLETE;
    ELSIF timedOut THEN
        GVL_Unit.state := E_UnitState.ABORTING;
    END_IF

E_UnitState.COMPLETE:
    // Run finished
    GVL_HMI.Sts.statusText := 'Run complete. Press Reset for the next run.';
    IF GVL_Buttons.pressed.reset THEN
        GVL_Unit.state := E_UnitState.RESETTING;
    END_IF

E_UnitState.ABORTING:
    // Fault or Abort: every module turns RF and gas off and closes valves; wait until RF and gas are off
    GVL_HMI.Sts.statusText := 'Aborting: microwave off, gas off, valves closing';
    // Stay here at least ABORT_MIN_TIME so every module (vacuum, door, ...) sees ABORTING and stops
    timedOut := stateTimer.ET > SAFE_TIMEOUT;
    IF (rfAndGasOff AND stateTimer.ET >= ABORT_MIN_TIME) OR timedOut THEN
        GVL_Unit.state := E_UnitState.ABORTED;  // on timeout the outputs alarm will show why
    END_IF

E_UnitState.ABORTED:
    // Safe. Waiting for the operator to fix the cause and press Reset
    IF rfAndGasOff THEN
        GVL_HMI.Sts.statusText := 'Aborted. Press Reset to go to Stopped.';
    ELSE
        GVL_HMI.Sts.statusText := 'Aborted, but microwave or gas is still on: check outputs';
    END_IF
    IF GVL_Buttons.pressed.reset THEN
        GVL_Unit.state := E_UnitState.CLEARING;
    END_IF

E_UnitState.CLEARING:
    // Alarm reset was sent with Reset; wait for ABORT alarms to clear
    GVL_HMI.Sts.statusText := 'Clearing: waiting for abort alarms to clear';
    timedOut := stateTimer.ET > RESET_TIMEOUT;
    IF NOT GVL_Alarms.summary.abortActive THEN
        GVL_Unit.state := E_UnitState.STOPPED;
    ELSIF timedOut THEN
        GVL_Unit.state := E_UnitState.ABORTED;  // an abort alarm is still there
    END_IF

ELSE
    // Unknown number (should never happen): treat as an abort
    GVL_Unit.state := E_UnitState.ABORTING;
END_CASE

// ---------- start conditions ----------

GVL_Unit.blockers.notAutoMode := GVL_Unit.mode <> E_UnitMode.AUTO;
GVL_Unit.blockers.notIdle := GVL_Unit.state <> E_UnitState.IDLE;
GVL_Unit.blockers.alarmOnList := GVL_Alarms.summary.startInhibitActive OR GVL_Alarms.summary.holdActive
                              OR GVL_Alarms.summary.abortActive;
GVL_Unit.blockers.safetyRelayOpen := NOT GVL.model.safety_relay_ok.ACTIVE;
GVL_Unit.blockers.doorNotClosed := NOT GVL.model.door_switch.ACTIVE;
GVL_Unit.blockers.noValidRecipe := NOT selectedRecipeOk;

// ---------- publish to the HMI ----------

GVL_HMI.Sts.startBlockers := 0;
GVL_HMI.Sts.startBlockers.0 := GVL_Unit.blockers.notAutoMode;
GVL_HMI.Sts.startBlockers.1 := GVL_Unit.blockers.notIdle;
GVL_HMI.Sts.startBlockers.2 := GVL_Unit.blockers.alarmOnList;
GVL_HMI.Sts.startBlockers.3 := GVL_Unit.blockers.safetyRelayOpen;
GVL_HMI.Sts.startBlockers.4 := GVL_Unit.blockers.doorNotClosed;
GVL_HMI.Sts.startBlockers.5 := GVL_Unit.blockers.noValidRecipe;
GVL_HMI.Sts.canStart := GVL_HMI.Sts.startBlockers = 0;
GVL_HMI.Sts.unitState := GVL_Unit.state;
GVL_HMI.Sts.unitMode := GVL_Unit.mode;
GVL_HMI.Sts.held := GVL_Unit.state = E_UnitState.HELD;  // a BOOL, because the HMI shows buttons from BOOLs only
IF GVL_Unit.state = E_UnitState.IDLE OR GVL_Unit.state = E_UnitState.STOPPED THEN
    GVL_HMI.Sts.recipeNumber := selected;  // show what Start would run
ELSE
    GVL_HMI.Sts.recipeNumber := GVL_Unit.runningRecipeNumber;
END_IF
END_PROGRAM

// Light tower and its HMI mirror. Green = running, amber = needs the operator, red = alarm.
PROGRAM LightTower_PRG
GVL.model.light_green.permissives.0 := GVL_Unit.state = E_UnitState.EXECUTE
                                    OR GVL_Unit.state = E_UnitState.STARTING
                                    OR GVL_Unit.state = E_UnitState.UNHOLDING
                                    OR GVL_Unit.state = E_UnitState.COMPLETING;
GVL.model.light_amber.permissives.0 := GVL_Unit.state = E_UnitState.IDLE
                                    OR GVL_Unit.state = E_UnitState.HOLDING
                                    OR GVL_Unit.state = E_UnitState.HELD
                                    OR GVL_Unit.state = E_UnitState.COMPLETE
                                    OR GVL_Unit.state = E_UnitState.STOPPED;
GVL.model.light_red.permissives.0 := GVL_Alarms.summary.worstSeverity > E_AlarmSeverity.WARNING
                                  OR GVL_Unit.state = E_UnitState.ABORTING
                                  OR GVL_Unit.state = E_UnitState.ABORTED;
END_PROGRAM
