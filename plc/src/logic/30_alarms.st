// Alarm manager. Rockwell analogy: Alarm_FB is like an ALMD instruction, one instance per alarm.
// The full alarm list, with text and what to check, is Alarms_PRG. docs/alarms.csv is generated from it.

TYPE ST_AlarmSummary :
STRUCT
    latchedCount       : INT;              // alarms on the alarm list (latched, not yet reset)
    unackedCount       : INT;              // alarms the operator has not acknowledged
    worstSeverity      : E_AlarmSeverity;  // most serious alarm on the list
    abortActive        : BOOL;             // an ABORT alarm is on the list: the run must abort
    holdActive         : BOOL;             // a HOLD alarm is on the list: the run must pause
    startInhibitActive : BOOL;             // a START_INHIBIT alarm is on the list: Start is blocked
END_STRUCT
END_TYPE

{attribute 'qualified_only'}
VAR_GLOBAL
    ackAll   : BOOL;             // TRUE for one scan: acknowledge every alarm (silences the horn)
    resetAll : BOOL;             // TRUE for one scan: clear alarms whose cause has gone away
    summary  : ST_AlarmSummary;  // alarm totals; unit control reacts to these
    counting : ST_AlarmSummary;  // scratch totals while Alarms_PRG runs; read summary instead
END_VAR
// object: GVL_Alarms

// One alarm. Latches when its condition has been TRUE for delay_s, stays on the list until
// it is reset with the condition gone, and puts its bit in GVL_HMI.Alarm for the HMI event log.
FUNCTION_BLOCK Alarm_FB
VAR_INPUT
    number    : INT;              // alarm number 0-127, the bit the HMI event log watches
    severity  : E_AlarmSeverity;  // what the machine does while this alarm is on the list
    delay_s   : REAL;             // condition must stay TRUE this long before the alarm trips
    condition : BOOL;             // TRUE = the fault is present right now
END_VAR
VAR_OUTPUT
    alarm : ST_Alarm;  // this alarm's state: active, latched, acked
END_VAR
VAR
    delayTimer : TON;   // filters short blips in the condition
    wordIndex  : INT;   // which WORD of GVL_HMI.Alarm holds this alarm
    bitMask    : WORD;  // which bit of that WORD
END_VAR

// Condition must last delay_s before it counts
delayTimer(IN := condition, PT := SecondsToTime(delay_s));
alarm.severity := severity;
alarm.active := delayTimer.Q;

// New alarm: put it on the list and wait for the operator to acknowledge it
IF alarm.active AND NOT alarm.latched THEN
    alarm.latched := TRUE;
    alarm.acked := FALSE;
END_IF

// Acknowledge button
IF GVL_Alarms.ackAll THEN
    alarm.acked := TRUE;
END_IF

// Reset button: only clears the alarm once its cause has gone
IF GVL_Alarms.resetAll AND NOT alarm.active THEN
    alarm.latched := FALSE;
END_IF

// Add this alarm to the totals
IF alarm.latched THEN
    GVL_Alarms.counting.latchedCount := GVL_Alarms.counting.latchedCount + 1;
    IF NOT alarm.acked THEN
        GVL_Alarms.counting.unackedCount := GVL_Alarms.counting.unackedCount + 1;
    END_IF
    IF severity > GVL_Alarms.counting.worstSeverity THEN
        GVL_Alarms.counting.worstSeverity := severity;
    END_IF
    CASE severity OF
        E_AlarmSeverity.ABORT:         GVL_Alarms.counting.abortActive := TRUE;
        E_AlarmSeverity.HOLD:          GVL_Alarms.counting.holdActive := TRUE;
        E_AlarmSeverity.START_INHIBIT: GVL_Alarms.counting.startInhibitActive := TRUE;
    END_CASE
END_IF

// Publish to the HMI: alarm n is bit (n MOD 16) of word (n / 16)
IF number >= 0 AND number < GVL_Const.MAX_ALARMS THEN
    wordIndex := number / 16;
    bitMask := SHL(WORD#1, number MOD 16);
    IF alarm.latched THEN
        GVL_HMI.Alarm.active[wordIndex] := GVL_HMI.Alarm.active[wordIndex] OR bitMask;
    ELSE
        GVL_HMI.Alarm.active[wordIndex] := GVL_HMI.Alarm.active[wordIndex] AND NOT bitMask;
    END_IF
    IF alarm.latched AND NOT alarm.acked THEN
        GVL_HMI.Alarm.unacked[wordIndex] := GVL_HMI.Alarm.unacked[wordIndex] OR bitMask;
    ELSE
        GVL_HMI.Alarm.unacked[wordIndex] := GVL_HMI.Alarm.unacked[wordIndex] AND NOT bitMask;
    END_IF
END_IF
END_FUNCTION_BLOCK

// THE ALARM LIST. One call per alarm, in number order. Each call has two comment lines:
// "Alarm n: <text the HMI shows>" and "Check: <what the technician should look at>".
// Number ranges: 0-19 safety and machine, 20-39 vacuum, 40-59 gas and pressure,
// 60-79 microwave, 80-99 door, 100-119 recipe and tests, 120-127 spare.
// tools/alarm_table.py reads this program to build docs/alarms.csv for the HMI event log.
PROGRAM Alarms_PRG
VAR
    anyGasOn : BOOL;  // at least one gas valve is open
    checkFlow : BOOL; // flow tolerance alarms are on (off in Manual with Ignore tolerances)

    // --- 0-19 safety and machine ---
    safetyRelayOpen         : Alarm_FB;  // 0
    microwaveGeneratorFault : Alarm_FB;  // 1
    chamberOverTemperature  : Alarm_FB;  // 2
    overPressureWithGasOn   : Alarm_FB;  // 3
    doorOpenUnderVacuum     : Alarm_FB;  // 4
    hmiCommunicationLost    : Alarm_FB;  // 5
    // --- 20-39 vacuum ---
    pumpdownDoorNotClosed   : Alarm_FB;  // 20
    vacuumValveDidNotMove   : Alarm_FB;  // 21
    crossoverNotReached     : Alarm_FB;  // 22
    basePressureNotReached  : Alarm_FB;  // 23
    atmosphereNotReached    : Alarm_FB;  // 24
    // --- 40-59 gas and pressure ---
    mfc1FlowFault           : Alarm_FB;  // 40
    mfc2FlowFault           : Alarm_FB;  // 41
    mfc3FlowFault           : Alarm_FB;  // 42
    mfc4FlowFault           : Alarm_FB;  // 43
    gasValvesDidNotOpen     : Alarm_FB;  // 44
    gasFlowNotStable        : Alarm_FB;  // 45
    pressureControllerLost  : Alarm_FB;  // 46
    stepPressureNotReached  : Alarm_FB;  // 47
    // --- 60-79 microwave ---
    microwaveInterlockNotMade : Alarm_FB;  // 60
    microwaveDidNotStabilize  : Alarm_FB;  // 61
    microwaveOutOfTolerance   : Alarm_FB;  // 62
    // --- 80-99 door ---
    doorDriveError          : Alarm_FB;  // 80
    doorDidNotOpen          : Alarm_FB;  // 81
    doorDidNotClose         : Alarm_FB;  // 82
    doorNotSafeToOpen       : Alarm_FB;  // 83
    doorDriveNotTalking     : Alarm_FB;  // 84
    doorDriveReportsFault   : Alarm_FB;  // 85
    // --- 100-119 recipe and tests ---
    endpointNotFound        : Alarm_FB;  // 100
END_VAR

// Start the totals from zero; every Alarm_FB call below adds to them
GVL_Alarms.counting.latchedCount := 0;
GVL_Alarms.counting.unackedCount := 0;
GVL_Alarms.counting.worstSeverity := E_AlarmSeverity.NONE;
GVL_Alarms.counting.abortActive := FALSE;
GVL_Alarms.counting.holdActive := FALSE;
GVL_Alarms.counting.startInhibitActive := FALSE;

// Alarm buttons from the HMI (each lasts one scan)
GVL_Alarms.ackAll := GVL_Buttons.pressed.alarmAck;
GVL_Alarms.resetAll := GVL_Buttons.pressed.alarmReset OR GVL_Buttons.pressed.reset;

anyGasOn := GVL.model.mfc01.enabled.ACTIVE OR GVL.model.mfc02.enabled.ACTIVE
         OR GVL.model.mfc03.enabled.ACTIVE OR GVL.model.mfc04.enabled.ACTIVE;

checkFlow := NOT (GVL_HMI.Manual.ignoreTolerances AND GVL_Unit.mode <> E_UnitMode.AUTO);

// ---------- 0-19 safety and machine ----------

// Alarm 0: E-stop pressed or safety relay open
// Check: E-stop buttons, door interlock switches, safety relay LEDs
safetyRelayOpen(number := 0, severity := E_AlarmSeverity.ABORT, delay_s := 0,
    condition := NOT GVL.model.safety_relay_ok.ACTIVE);

// Alarm 1: Microwave generator fault
// Check: generator front panel fault light, cooling water, 24 VAC microwave interlock
microwaveGeneratorFault(number := 1, severity := E_AlarmSeverity.ABORT, delay_s := 0.5,
    condition := GVL.model.microwave_alarm.ACTIVE);

// Alarm 2: Chamber over temperature
// Check: chamber temperature reading, thermocouple wiring, Max temperature on the Settings screen
chamberOverTemperature(number := 2, severity := E_AlarmSeverity.ABORT, delay_s := 2,
    condition := GVL.model.tc_temp.VALUE > GVL_Persist.settings.maxTemp_C);

// Alarm 3: Chamber pressure too high with gas on
// Check: roughing pump running, vacuum valve open, MFC setpoints, Max pressure with gas setting
overPressureWithGasOn(number := 3, severity := E_AlarmSeverity.ABORT, delay_s := 2,
    condition := anyGasOn AND GVL.model.press_gauge.VALUE > GVL_Persist.settings.maxPressureWithGas_mbar);

// Alarm 4: Door not closed while the chamber is under vacuum
// Check: door closed switch and its wiring, door seal, atmosphere switch
doorOpenUnderVacuum(number := 4, severity := E_AlarmSeverity.ABORT, delay_s := 1,
    condition := NOT GVL.model.door_switch.ACTIVE AND NOT GVL.model.atm_switch.ACTIVE);

// Alarm 5: HMI not communicating
// Check: Ethernet cable between HMI and PLC, HMI running its project
hmiCommunicationLost(number := 5, severity := E_AlarmSeverity.START_INHIBIT, delay_s := 0,
    condition := NOT GVL_HMI.Sts.hmiCommOk);

// ---------- 20-39 vacuum (faults come from Vacuum_PRG; they pause a run) ----------

// Alarm 20: Pumpdown: door not closed
// Check: door fully closed, door closed switch and its wiring
pumpdownDoorNotClosed(number := 20, severity := E_AlarmSeverity.HOLD, delay_s := 0,
    condition := GVL_Vacuum.doorNotClosedTimeout);

// Alarm 21: Roughing or vent valve did not move
// Check: valve air supply, solenoid and its output, valve position switch
vacuumValveDidNotMove(number := 21, severity := E_AlarmSeverity.HOLD, delay_s := 0,
    condition := GVL_Vacuum.valveDidNotMove);

// Alarm 22: Chamber did not rough down (crossover pressure not reached)
// Check: roughing pump running, door seal and O-ring, vent valve fully closed, pressure gauge
crossoverNotReached(number := 22, severity := E_AlarmSeverity.HOLD, delay_s := 0,
    condition := GVL_Vacuum.crossoverNotReached);

// Alarm 23: Base pressure not reached in time
// Check: leaks (door seal, gas fittings), pump oil and condition, Pumpdown timeout setting
basePressureNotReached(number := 23, severity := E_AlarmSeverity.HOLD, delay_s := 0,
    condition := GVL_Vacuum.basePressureNotReached);

// Alarm 24: Vent did not reach atmosphere in time
// Check: nitrogen supply pressure, vent valve opening, atmosphere switch, Vent timeout setting
atmosphereNotReached(number := 24, severity := E_AlarmSeverity.HOLD, delay_s := 0,
    condition := GVL_Vacuum.atmosphereNotReached);

// ---------- 40-59 gas and pressure ----------

// Alarm 40: MFC 1 flow out of tolerance
// Check: gas 1 supply pressure and valve, MFC 1 cable, MFC tolerance setting
mfc1FlowFault(number := 40, severity := E_AlarmSeverity.HOLD, delay_s := 0,
    condition := checkFlow AND GVL.model.mfc01.faulted);

// Alarm 41: MFC 2 flow out of tolerance
// Check: gas 2 supply pressure and valve, MFC 2 cable, MFC tolerance setting
mfc2FlowFault(number := 41, severity := E_AlarmSeverity.HOLD, delay_s := 0,
    condition := checkFlow AND GVL.model.mfc02.faulted);

// Alarm 42: MFC 3 flow out of tolerance
// Check: gas 3 supply pressure and valve, MFC 3 cable, MFC tolerance setting
mfc3FlowFault(number := 42, severity := E_AlarmSeverity.HOLD, delay_s := 0,
    condition := checkFlow AND GVL.model.mfc03.faulted);

// Alarm 43: MFC 4 flow out of tolerance
// Check: gas 4 supply pressure and valve, MFC 4 cable, MFC tolerance setting
mfc4FlowFault(number := 43, severity := E_AlarmSeverity.HOLD, delay_s := 0,
    condition := checkFlow AND GVL.model.mfc04.faulted);

// Alarm 44: Gas valve did not open or close
// Check: interlocks on the gas valves (vacuum, atmosphere switch, vent), valve air and solenoids
gasValvesDidNotOpen(number := 44, severity := E_AlarmSeverity.HOLD, delay_s := 0,
    condition := GVL_Gas.valvesDidNotOpen);

// Alarm 45: Gas flows did not settle in time
// Check: gas supply pressures, MFC readings against setpoints, MFC tolerance setting
gasFlowNotStable(number := 45, severity := E_AlarmSeverity.HOLD, delay_s := 0,
    condition := checkFlow AND GVL_Gas.flowNotStable);

// Alarm 46: Pressure controller not answering
// Check: RS-232 cable to the T2BA, T2BA powered, serial settings in T2baSerial_FB (or analog wiring)
pressureControllerLost(number := 46, severity := E_AlarmSeverity.START_INHIBIT, delay_s := 0,
    condition := NOT GVL_Pressure.controllerOk);

// Alarm 47: Recipe step: gas flow and pressure not stable in time
// Check: step pressure setpoint is reachable with its flows, throttle valve, step pressure alarm delay
stepPressureNotReached(number := 47, severity := E_AlarmSeverity.HOLD, delay_s := 0,
    condition := GVL_Recipe.pressureNotReached);

// ---------- 60-79 microwave ----------

// Alarm 60: Microwave could not turn on (interlock missing)
// Check: Interlocks_PRG ps_enable bits: safety relay, door closed, under vacuum, gas on
microwaveInterlockNotMade(number := 60, severity := E_AlarmSeverity.HOLD, delay_s := 0,
    condition := GVL_Microwave.interlockNotMade);

// Alarm 61: Microwave power did not settle at start-up
// Check: generator power setpoint and forward power reading, tuning, Power stabilisation settings
microwaveDidNotStabilize(number := 61, severity := E_AlarmSeverity.HOLD, delay_s := 0,
    condition := GVL_Microwave.powerDidNotStabilize);

// Alarm 62: Microwave power out of tolerance
// Check: generator, magnetron, reflected power and tuning, Power tolerance settings
microwaveOutOfTolerance(number := 62, severity := E_AlarmSeverity.HOLD, delay_s := 0,
    condition := GVL_Microwave.powerOutOfTolerance);

// ---------- 80-99 door ----------

// Alarm 80: Door drive error
// Check: AMCI drive status LEDs, motor cable, then Reset door fault on the Manual screen
doorDriveError(number := 80, severity := E_AlarmSeverity.START_INHIBIT, delay_s := 0.5,
    condition := GVL.model.door_drive_error.ACTIVE);

// Alarm 81: Door did not open in time
// Check: door open switch, door mechanism not jammed, Door alarm delay setting
doorDidNotOpen(number := 81, severity := E_AlarmSeverity.START_INHIBIT, delay_s := 0,
    condition := GVL_Door.openTimedOut);

// Alarm 82: Door did not close in time
// Check: nothing in the door path, door closed switch, close speeds and pulses on Door Setup
doorDidNotClose(number := 82, severity := E_AlarmSeverity.START_INHIBIT, delay_s := 0,
    condition := GVL_Door.closeTimedOut);

// Alarm 83: Door open refused: chamber not at atmosphere
// Check: vent the chamber first; atmosphere switch; roughing valve closed
doorNotSafeToOpen(number := 83, severity := E_AlarmSeverity.WARNING, delay_s := 0,
    condition := GVL_Door.notSafeToOpen);

// Alarm 84: Door drive not communicating
// Check: Ethernet cable to the AMCI drive, drive power, drive IP address in the device tree
doorDriveNotTalking(number := 84, severity := E_AlarmSeverity.START_INHIBIT, delay_s := 0,
    condition := NOT GVL_HMI.Sts.doorCommOk);

// Alarm 85: Door drive reports a fault (driver, input or command error)
// Check: AMCI drive LEDs, motor cable, limit inputs, then Reset door fault on the Manual screen
doorDriveReportsFault(number := 85, severity := E_AlarmSeverity.START_INHIBIT, delay_s := 0,
    condition := GVL_Door.driveFaulted);

// ---------- 100-119 recipe and tests ----------

// Alarm 100: Endpoint not seen; step ended on its longest time
// Check: endpoint detector signal, the step's endpoint level/slope/change settings
endpointNotFound(number := 100, severity := E_AlarmSeverity.WARNING, delay_s := 0,
    condition := GVL_Recipe.endpointNotFound);

// Publish the totals
GVL_Alarms.summary := GVL_Alarms.counting;
GVL_HMI.Alarm.activeCount := GVL_Alarms.summary.latchedCount;
GVL_HMI.Alarm.worstSeverity := GVL_Alarms.summary.worstSeverity;

// Horn sounds while any alarm is not acknowledged
GVL_HMI.Sts.horn := GVL_Alarms.summary.unackedCount > 0;
GVL.model.horn.permissives.0 := GVL_HMI.Sts.horn;
END_PROGRAM
