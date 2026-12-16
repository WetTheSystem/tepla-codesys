// Contract v3 structs. Every array the HMI sees starts at 0 with element 0 unused, so HMI index = PLC index. Units are at the end of names (_mbar, _sccm, _W, _s, _C, _pct).
// Times the HMI edits are REAL seconds so they show as plain numbers.

TYPE ST_RecipeStep :
STRUCT
    enabled               : BOOL;              // step runs only when TRUE
    endMode               : E_EndMode;         // what ends the step: time or endpoint signal
    mfcSp_sccm            : ARRAY[0..4] OF REAL; // gas flow setpoint for MFC 1-4 ([0] unused)
    pressureSp_mbar       : REAL;              // chamber pressure to hold during the step
    pressureAlarmDelay_s  : REAL := 20;        // alarm if pressure is not reached in this time
    powerEnabled          : BOOL := TRUE;      // FALSE = gas-only step, no plasma
    powerSp_W             : REAL;              // microwave power setpoint
    processTime_s         : REAL;              // time mode: step length. Endpoint modes: longest allowed wait
    endpointDelay_s       : REAL;              // ignore the endpoint signal for this long after plasma is stable
    endpointLevel         : REAL;              // EPD_ABS: end when the signal reaches this level
    endpointSlope_pctPer10s : REAL;            // EPD_SLOPE: end when the signal changes less than this per 10 s
    endpointChange_pct    : REAL;              // EPD_REL: end when the signal has changed this % from its start
    overetch_s            : REAL;              // extra etch time after the endpoint
END_STRUCT
END_TYPE

TYPE ST_Recipe :
STRUCT
    name    : STRING(31);                     // recipe name shown on the HMI
    comment : STRING(63);                     // free text for the operator
    ventAfterRun : BOOL := FALSE;             // TRUE = vent to atmosphere after the run; FALSE = stay at base pressure
    steps   : ARRAY[0..10] OF ST_RecipeStep;  // steps 1-10 run in order ([0] unused); disabled steps are skipped
END_STRUCT
END_TYPE

TYPE ST_Alarm :
STRUCT
    severity : E_AlarmSeverity;  // what the machine does when this alarm trips
    active   : BOOL;             // the fault condition is present right now
    latched  : BOOL;             // stays on until Reset with the condition gone
    acked    : BOOL;             // operator has acknowledged it
    timeOn   : DT;               // when it last tripped
END_STRUCT
END_TYPE

TYPE ST_Settings :
STRUCT
    // --- vacuum ---
    basePressure_mbar        : REAL := 1.0;     // pumpdown is done below this pressure
    crossoverPressure_mbar   : REAL := 100.0;   // chamber must pass this to prove the door sealed
    interlockPressure_mbar   : REAL := 900.0;   // above this the chamber counts as not under vacuum
    maxPressureWithGas_mbar  : REAL := 12.5;    // abort if pressure goes above this with gas on
    pumpdownTimeout_s        : REAL := 100;     // alarm if base pressure is not reached in this time
    ventTimeout_s            : REAL := 90;      // alarm if atmosphere is not reached in this time
    overventTime_s           : REAL := 5;       // keep venting this long after the ATM switch
    purgeTime_s              : REAL := 0;       // pump-out time after the recipe
    leakCheckTime_s          : REAL := 60;      // length of the leak-up test
    leakAllowed_mbarPerMin   : REAL := 0.1;     // leak-up test fails above this rate
    // --- gas and pressure ---
    gasName                  : ARRAY[0..4] OF STRING(15) := ['', 'O2 500', 'N2 500', 'AR 500', 'CF4 200']; // label for MFC 1-4 ([0] unused)
    mfcFullScale_sccm        : ARRAY[0..4] OF REAL := [0, 500, 500, 500, 200];  // MFC 1-4 range ([0] unused)
    mfcAlarm_pct             : ARRAY[0..4] OF REAL := [0, 5, 5, 5, 5];       // flow tolerance for MFC 1-4 ([0] unused)
    mfcAlarmDelay_s          : ARRAY[0..4] OF REAL := [0, 6, 6, 6, 6];       // flow out of tolerance this long = alarm ([0] unused)
    gasStabTime_s            : REAL := 0;       // extra wait after flows are stable
    pressureStab_pct         : REAL := 10;      // pressure counts as stable within this % of setpoint
    pressureStabTime_s       : REAL := 8;       // ...for this long
    pressureCtlType          : E_PressureCtlType := E_PressureCtlType.ASCII_T2BA; // which pressure controller is fitted
    pressureFullScale_mbar   : REAL := 10;      // pressure controller range
    // --- microwave power ---
    powerStab_pct            : REAL := 5;       // power counts as stable within this % of setpoint
    powerStabTime_s          : REAL := 2;       // ...for this long
    powerAlarm_pct           : REAL := 10;      // power tolerance during the step
    powerAlarmDelay_s        : REAL := 10;      // power out of tolerance this long = alarm
    // --- temperature ---
    maxTemp_C                : REAL := 100;     // abort above this chamber temperature
    // --- door (AMCI SD4840E2 stepper, speeds in pulses/s) ---
    doorAlarmDelay_s         : REAL := 100;     // alarm if the door does not finish moving in this time
    doorOpenJogSpeed         : DINT := 9000;    // jog open speed
    doorOpenJogAccel         : DINT := 50;      // jog open acceleration
    doorOpenJogDecel         : DINT := 50;      // jog open deceleration
    doorCloseJogSpeed        : DINT := 2000;    // jog close speed
    doorCloseJogAccel        : DINT := 50;      // jog close acceleration
    doorCloseJogDecel        : DINT := 50;      // jog close deceleration
    doorInitialClosePulses   : DINT := 140000;  // fast close distance before the slow final close
    doorInitialCloseSpeed    : DINT := 9000;    // fast close speed
    doorInitialCloseAccel    : DINT := 50;      // fast close acceleration
    doorInitialCloseDecel    : DINT := 50;      // fast close deceleration
END_STRUCT
END_TYPE

// ---------- members of GVL_HMI ----------

TYPE ST_HmiCmd :
STRUCT
    // Buttons: the HMI sets TRUE, the PLC acts and clears it.
    start         : BOOL;        // run the selected recipe
    stop          : BOOL;        // end the run cleanly: purge, pump to base pressure, stay under vacuum
    stopAndVent   : BOOL;        // same as stop, then vent to atmosphere
    abort         : BOOL;        // stop now: RF off, gas off, valves closed
    reset         : BOOL;        // get ready to run again after stop/abort/complete
    hold          : BOOL;        // pause the run
    unhold        : BOOL;        // continue a paused run
    skipStep      : BOOL;        // end the current recipe step early
    pumpdown      : BOOL;        // pump the chamber down (not running a recipe)
    vent          : BOOL;        // vent the chamber to atmosphere
    doorOpen      : BOOL;        // open the door (only at atmosphere)
    doorClose     : BOOL;        // close the door
    alarmAck      : BOOL;        // acknowledge all alarms (silences the horn)
    alarmReset    : BOOL;        // clear alarms whose cause is gone
    applySettings : BOOL;        // check the Settings screen values and save them
    modeRequest   : E_UnitMode;  // mode the operator asked for; PLC shows the result in Sts.unitMode
    heartbeat     : UINT;        // HMI counts this up every second so the PLC knows it is alive
END_STRUCT
END_TYPE

TYPE ST_HmiSts :
STRUCT
    interfaceVersion : UINT;              // version of this tag list; HMI checks it matches
    heartbeatEcho    : UINT;              // PLC copies Cmd.heartbeat back
    hmiCommOk        : BOOL;              // FALSE if the HMI heartbeat stopped
    statusText       : STRING(80);        // what the machine is doing or waiting for, in words
    vacuumText       : STRING(80);        // what the vacuum sequence is doing
    doorText         : STRING(80);        // what the door is doing
    unitState        : E_UnitState;       // machine state (Idle, Running, Held, ...)
    unitMode         : E_UnitMode;        // Auto, Manual or Maintenance
    held             : BOOL;              // TRUE while the run is paused by Hold (HMI swaps Hold for Continue)
    stepPhase        : E_StepPhase;       // part of the recipe step now running
    chamberState     : E_ChamberState;    // atmosphere, pumping, at base, ...
    canStart         : BOOL;              // TRUE when Start will be accepted
    startBlockers    : DWORD;             // one bit per unmet start condition (0 = ready)
    lastResult       : E_CmdResult;       // result of the last command
    // --- recipe progress ---
    recipeNumber     : INT;               // recipe that is running or selected
    recipeName       : STRING(31);        // its name
    stepNumber       : INT;               // step running now
    stepCount        : INT;               // enabled steps in the recipe
    stepElapsed_s    : REAL;              // time in this step
    stepRemaining_s  : REAL;              // time left in this step (time mode)
    runElapsed_s     : REAL;              // time since Start
    // --- live values ---
    pressure_mbar    : REAL;              // chamber pressure
    pressureSp_mbar  : REAL;              // pressure setpoint in use
    throttlePos_pct  : REAL;              // throttle valve position, 100 = fully open
    pressureCtlOk    : BOOL;              // pressure controller is talking and not faulted
    mfcFlow_sccm     : ARRAY[0..4] OF REAL;  // measured flow, MFC 1-4 ([0] unused)
    mfcSp_sccm       : ARRAY[0..4] OF REAL;  // flow setpoint, MFC 1-4 ([0] unused)
    mfcOn            : ARRAY[0..4] OF BOOL;  // gas valve open, MFC 1-4 ([0] unused)
    mfcFault         : ARRAY[0..4] OF BOOL;  // flow out of tolerance, MFC 1-4 ([0] unused)
    powerSp_W        : REAL;              // microwave power setpoint
    forwardPower_W   : REAL;              // measured microwave power
    plasmaOn         : BOOL;              // microwave generator enabled
    chamberTemp_C    : REAL;              // chamber temperature
    endpointSignal   : REAL;              // endpoint detector reading
    endpointStart    : REAL;              // endpoint reading when the step began (for % change)
    // --- valves, switches, door ---
    vacuumValveOpen  : BOOL;              // roughing valve open
    ventValveOpen    : BOOL;              // vent valve open
    atAtmosphere     : BOOL;              // ATM pressure switch made
    safetyOk         : BOOL;              // safety relay healthy (E-stop and door interlock)
    doorClosed       : BOOL;              // door closed sensor
    doorOpen         : BOOL;              // door open sensor
    doorMoving       : BOOL;              // door motor is moving
    doorFault        : BOOL;              // door drive or sensor fault
    doorCommOk       : BOOL;              // PLC is talking to the door drive
    doorPosition     : DINT;              // door motor position in pulses
    // --- light tower ---
    lightGreen       : BOOL;              // running
    lightAmber       : BOOL;              // idle, held, or needs attention
    lightRed         : BOOL;              // alarm
    horn             : BOOL;              // new unacknowledged alarm
END_STRUCT
END_TYPE

TYPE ST_HmiRecipe :
STRUCT
    command  : E_RecipeCmd;      // HMI writes, PLC sets back to NONE when done
    number   : INT;              // recipe 1-20 the command acts on
    result   : E_CmdResult;      // outcome of the last command
    selected : INT;              // recipe that Start will run
    edit     : ST_Recipe;        // the recipe on the edit screen
    names    : ARRAY[0..20] OF STRING(31);  // names of recipes 1-20 for the pick list ([0] unused)
    problem  : STRING(80);       // why the last command failed, in words ('' when it worked)
    editUnsaved : BOOL;          // the edit screen has changes not yet saved
END_STRUCT
END_TYPE

TYPE ST_HmiDevice :
STRUCT
    pbAuto        : BOOL;   // button: hand this device back to the sequence
    pbManual      : BOOL;   // button: take manual control (Manual/Maintenance mode only)
    pbOn          : BOOL;   // button: turn on while in manual
    pbOff         : BOOL;   // button: turn off while in manual
    inManual      : BOOL;   // device is under manual control
    isOn          : BOOL;   // output is on
    manualAllowed : BOOL;   // manual control is permitted right now
END_STRUCT
END_TYPE

TYPE ST_HmiManual :
STRUCT
    // Accepted only in Manual or Maintenance mode.
    vacuumValve      : ST_HmiDevice;  // roughing pump valve
    ventValve        : ST_HmiDevice;  // vent valve
    microwave        : ST_HmiDevice;  // microwave generator enable
    pressureControl  : ST_HmiDevice;  // pressure controller enable
    mfc1             : ST_HmiDevice;  // gas 1
    mfc2             : ST_HmiDevice;  // gas 2
    mfc3             : ST_HmiDevice;  // gas 3
    mfc4             : ST_HmiDevice;  // gas 4
    mfcSp_sccm       : ARRAY[0..4] OF REAL;  // manual flow setpoint, MFC 1-4 ([0] unused)
    powerSp_W        : REAL;          // manual microwave power setpoint
    pressureSp_mbar  : REAL;          // manual pressure setpoint
    throttleOpen     : BOOL;          // button: open the throttle valve fully
    throttleClose    : BOOL;          // button: close the throttle valve
    throttleHalt     : BOOL;          // button: stop the throttle valve where it is
    throttleHome     : BOOL;          // button: home the throttle valve (can take a minute)
    doorJogOpen      : BOOL;          // hold to jog the door open
    doorJogClose     : BOOL;          // hold to jog the door closed
    doorStop         : BOOL;          // button: stop the door
    doorResetFault   : BOOL;          // button: clear a door drive fault
    ignoreTolerances : BOOL;          // switch: no flow/power tolerance alarms in manual
END_STRUCT
END_TYPE

TYPE ST_HmiAlarm :
STRUCT
    active          : ARRAY[0..7] OF WORD;  // alarm n is bit (n MOD 16) of word (n / 16); the HMI event log reads these
    unacked         : ARRAY[0..7] OF WORD;  // same layout: alarms not yet acknowledged
    activeCount     : INT;                  // number of active alarms
    worstSeverity   : E_AlarmSeverity;      // most serious active alarm
END_STRUCT
END_TYPE

TYPE ST_HmiTest :
STRUCT
    test        : E_SystemTest;  // which test to run (Maintenance mode only)
    mfc         : INT;           // MFC 1-4 for the MFC tests
    setpoint    : REAL;          // test flow in sccm
    start       : BOOL;          // button: start the test
    abort       : BOOL;          // button: stop the test
    running     : BOOL;          // test in progress
    done        : BOOL;          // test finished
    passed      : BOOL;          // result: TRUE = pass
    measured    : REAL;          // leak rate (mbar/min) or reading (sccm / mbar)
    limitLow    : REAL;          // pass if measured is at or above this
    limitHigh   : REAL;          // ...and at or below this
END_STRUCT
END_TYPE
