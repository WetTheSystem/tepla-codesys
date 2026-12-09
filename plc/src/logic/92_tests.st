// System tests (Maintenance mode only), started from the HMI Tests screen (GVL_HMI.Test).
// Carried over from the old Rockwell system tests:
//  - LEAK_UP:   pump down, close the roughing valve, measure how fast the pressure rises
//  - MFC_FLOW:  pump down, flow one MFC at the test setpoint, check its own flow reading
//  - MFC_PRESS: pump down, flow one MFC, report the chamber pressure it gives (compare with the log book)
// The tests drive the vacuum and gas modules through their commands, like the recipe executor does.

{attribute 'qualified_only'}
{attribute 'strict'}
TYPE E_TestStep :
(
    IDLE                   := 0,   // no test running
    PUMP_DOWN              := 10,  // pumping the chamber to base pressure
    ISOLATE_CHAMBER        := 20,  // LEAK_UP: roughing valve closed, letting the pressure settle
    MEASURE_LEAK           := 21,  // LEAK_UP: measuring the pressure rise for leakCheckTime_s
    START_GAS              := 30,  // MFC tests: gas on at the test flow, waiting until it is stable
    MEASURE_GAS            := 31,  // MFC tests: averaging the reading for 10 s
    FINISH                 := 40,  // gas off; result is shown
    STOPPED_BY_FAULT       := 90   // a module faulted or a step timed out; see statusText and alarms
) INT;
END_TYPE

{attribute 'qualified_only'}
VAR_GLOBAL
    step        : E_TestStep;   // what the system test is doing
    statusText  : STRING(80);   // what the system test is doing, in words
END_VAR
// object: GVL_Tests

PROGRAM SystemTests_PRG
VAR
    stepTimer        : TON;          // time in the current step
    lastStep         : E_TestStep;   // step on the previous scan
    entering         : BOOL;         // TRUE on the first scan of a step
    startPressure_mbar : REAL;       // LEAK_UP: pressure when measuring started
    sum              : REAL;         // MFC tests: sum of the readings
    samples          : DINT;         // MFC tests: number of readings summed
    reading          : REAL;         // MFC tests: this scan's reading (sccm or mbar)
    mfc              : INT;          // MFC 1-4 being tested
END_VAR
VAR CONSTANT
    PUMPDOWN_TIMEOUT : TIME := T#10M;  // the vacuum module has its own timeouts; this is a backstop
    SETTLE_TIME      : TIME := T#5S;   // LEAK_UP: wait after closing the valve before measuring
    GAS_TIMEOUT      : TIME := T#60S;  // gas must be stable within this
    MEASURE_TIME     : TIME := T#10S;  // MFC tests: averaging time
END_VAR

// ---------- buttons ----------
// Start only in Maintenance mode, with the unit not running a recipe
IF GVL_HMI.Test.start AND GVL_Tests.step = E_TestStep.IDLE THEN
    IF GVL_Unit.mode <> E_UnitMode.MAINTENANCE THEN
        GVL_Tests.statusText := 'Tests need Maintenance mode';
    ELSIF GVL_HMI.Test.test = E_SystemTest.NONE THEN
        GVL_Tests.statusText := 'Choose a test first';
    ELSIF GVL_HMI.Test.test <> E_SystemTest.LEAK_UP AND (GVL_HMI.Test.mfc < 1 OR GVL_HMI.Test.mfc > 4 OR GVL_HMI.Test.setpoint <= 0) THEN
        GVL_Tests.statusText := 'Choose MFC 1-4 and a test flow above 0';
    ELSE
        mfc := GVL_HMI.Test.mfc;
        GVL_HMI.Test.running := TRUE;
        GVL_HMI.Test.done := FALSE;
        GVL_HMI.Test.passed := FALSE;
        GVL_HMI.Test.measured := 0;
        GVL_Vacuum.command := E_VacuumCommand.PUMPDOWN;
        GVL_Tests.step := E_TestStep.PUMP_DOWN;
    END_IF
END_IF
GVL_HMI.Test.start := FALSE;

// Abort button, an abort alarm, or leaving Maintenance mode stops the test with the gas off
IF GVL_Tests.step <> E_TestStep.IDLE AND GVL_Tests.step <> E_TestStep.FINISH
   AND GVL_Tests.step <> E_TestStep.STOPPED_BY_FAULT
   AND (GVL_HMI.Test.abort OR GVL_Alarms.summary.abortActive OR GVL_Unit.mode <> E_UnitMode.MAINTENANCE) THEN
    GVL_Gas.command := E_GasCommand.OFF;
    GVL_Vacuum.command := E_VacuumCommand.CLOSE;
    GVL_Tests.statusText := 'Test stopped (Abort, alarm or mode change)';
    GVL_Tests.step := E_TestStep.STOPPED_BY_FAULT;
END_IF
GVL_HMI.Test.abort := FALSE;

// ---------- time in step ----------
entering := GVL_Tests.step <> lastStep;
IF entering THEN
    stepTimer(IN := FALSE);
    lastStep := GVL_Tests.step;
END_IF
stepTimer(IN := TRUE, PT := T#24H);

// ---------- the steps ----------
CASE GVL_Tests.step OF

E_TestStep.IDLE:
    // Waiting for the Start button
    GVL_HMI.Test.running := FALSE;
    IF GVL_Unit.mode <> E_UnitMode.MAINTENANCE THEN
        GVL_Tests.statusText := 'Tests need Maintenance mode';
    END_IF

E_TestStep.PUMP_DOWN:
    // Pump down first (every test starts from base pressure)
    GVL_Tests.statusText := 'Test: pumping down';
    IF GVL_Vacuum.atBasePressure THEN
        IF GVL_HMI.Test.test = E_SystemTest.LEAK_UP THEN
            GVL_Vacuum.command := E_VacuumCommand.CLOSE;   // roughing valve closed
            GVL_Tests.step := E_TestStep.ISOLATE_CHAMBER;
        ELSE
            GVL_Tests.step := E_TestStep.START_GAS;
        END_IF
    ELSIF GVL_Vacuum.step = E_VacuumStep.FAULTED OR stepTimer.ET > PUMPDOWN_TIMEOUT THEN
        GVL_Tests.statusText := 'Test stopped: pumpdown failed';
        GVL_Tests.step := E_TestStep.STOPPED_BY_FAULT;
    END_IF

E_TestStep.ISOLATE_CHAMBER:
    // LEAK_UP: roughing valve closed; let the pressure settle before measuring
    GVL_Tests.statusText := 'Leak-up: chamber isolated, settling';
    IF stepTimer.ET > SETTLE_TIME THEN
        startPressure_mbar := GVL.model.press_gauge.VALUE;
        GVL_Tests.step := E_TestStep.MEASURE_LEAK;
    END_IF

E_TestStep.MEASURE_LEAK:
    // LEAK_UP: watch the pressure rise; rate = rise / minutes
    GVL_Tests.statusText := 'Leak-up: measuring pressure rise';
    GVL_HMI.Test.limitLow := 0;
    GVL_HMI.Test.limitHigh := GVL_Persist.settings.leakAllowed_mbarPerMin;
    IF stepTimer.ET > T#1S THEN
        GVL_HMI.Test.measured := (GVL.model.press_gauge.VALUE - startPressure_mbar) / (TimeToSeconds(stepTimer.ET) / 60);
    END_IF
    IF TimeToSeconds(stepTimer.ET) >= GVL_Persist.settings.leakCheckTime_s THEN
        GVL_HMI.Test.passed := GVL_HMI.Test.measured <= GVL_HMI.Test.limitHigh;
        GVL_Tests.step := E_TestStep.FINISH;
    END_IF

E_TestStep.START_GAS:
    // MFC tests: only the chosen MFC flows, at the test setpoint
    GVL_Tests.statusText := 'MFC test: starting gas';
    IF entering THEN
        GVL_Gas.setpoint_sccm[1] := 0;
        GVL_Gas.setpoint_sccm[2] := 0;
        GVL_Gas.setpoint_sccm[3] := 0;
        GVL_Gas.setpoint_sccm[4] := 0;
        GVL_Gas.setpoint_sccm[mfc] := GVL_HMI.Test.setpoint;
        GVL_Gas.command := E_GasCommand.FLOW;
    ELSIF GVL_Gas.step = E_GasStep.FLOWING THEN
        GVL_Tests.step := E_TestStep.MEASURE_GAS;
    ELSIF GVL_Gas.step = E_GasStep.FAULTED OR stepTimer.ET > GAS_TIMEOUT THEN
        GVL_Gas.command := E_GasCommand.OFF;
        GVL_Tests.statusText := 'MFC test stopped: gas did not become stable';
        GVL_Tests.step := E_TestStep.STOPPED_BY_FAULT;
    END_IF

E_TestStep.MEASURE_GAS:
    // MFC tests: average the reading for 10 s
    GVL_Tests.statusText := 'MFC test: measuring';
    IF entering THEN
        sum := 0;
        samples := 0;
    END_IF
    IF GVL_HMI.Test.test = E_SystemTest.MFC_FLOW THEN
        CASE mfc OF
            1: reading := GVL.model.mfc01.feedback.VALUE;
            2: reading := GVL.model.mfc02.feedback.VALUE;
            3: reading := GVL.model.mfc03.feedback.VALUE;
            4: reading := GVL.model.mfc04.feedback.VALUE;
        END_CASE
        // Pass band: the MFC's alarm tolerance around the test setpoint
        GVL_HMI.Test.limitLow := GVL_HMI.Test.setpoint * (1 - GVL_Persist.settings.mfcAlarm_pct[mfc] / 100);
        GVL_HMI.Test.limitHigh := GVL_HMI.Test.setpoint * (1 + GVL_Persist.settings.mfcAlarm_pct[mfc] / 100);
    ELSE
        reading := GVL.model.press_gauge.VALUE;  // MFC_PRESS: limits are typed in on the HMI from the log book
    END_IF
    sum := sum + reading;
    samples := samples + 1;
    GVL_HMI.Test.measured := sum / DINT_TO_REAL(samples);
    IF stepTimer.ET >= MEASURE_TIME THEN
        IF GVL_HMI.Test.test = E_SystemTest.MFC_PRESS AND GVL_HMI.Test.limitHigh <= 0 THEN
            GVL_HMI.Test.passed := TRUE;   // no limits typed in: report the pressure only
        ELSE
            GVL_HMI.Test.passed := GVL_HMI.Test.measured >= GVL_HMI.Test.limitLow
                               AND GVL_HMI.Test.measured <= GVL_HMI.Test.limitHigh;
        END_IF
        GVL_Gas.command := E_GasCommand.OFF;
        GVL_Tests.step := E_TestStep.FINISH;
    END_IF

E_TestStep.FINISH:
    // Test done; the chamber stays under vacuum (Vent from the Manual screen when needed)
    IF GVL_HMI.Test.passed THEN
        GVL_Tests.statusText := 'Test finished: PASSED';
    ELSE
        GVL_Tests.statusText := 'Test finished: FAILED';
    END_IF
    GVL_HMI.Test.running := FALSE;
    GVL_HMI.Test.done := TRUE;
    GVL_Tests.step := E_TestStep.IDLE;

E_TestStep.STOPPED_BY_FAULT:
    // Gas off; the result is not valid
    GVL_HMI.Test.running := FALSE;
    GVL_HMI.Test.done := TRUE;
    GVL_HMI.Test.passed := FALSE;
    GVL_Tests.step := E_TestStep.IDLE;

END_CASE

// While the leak-up runs, the chamber is isolated on purpose: show that on the HMI
IF GVL_Tests.step = E_TestStep.ISOLATE_CHAMBER OR GVL_Tests.step = E_TestStep.MEASURE_LEAK THEN
    GVL_HMI.Sts.chamberState := E_ChamberState.LEAK_CHECK;
END_IF
END_PROGRAM
