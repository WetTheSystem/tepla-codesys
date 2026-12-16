// The HMI side of the PLC. HmiInput_PRG runs first in the scan, HmiOutput_PRG runs last.
// Rule: logic never reads GVL_HMI.Cmd buttons directly. It reads GVL_Buttons.pressed, where
// every button lasts exactly one scan, so a press can never be missed or acted on twice.

{attribute 'qualified_only'}
VAR_GLOBAL
    pressed : ST_HmiCmd;  // HMI buttons pressed this scan (each is TRUE for one scan only)
END_VAR
// object: GVL_Buttons

// Checks every value on the Settings screen. Returns TRUE when all are in range.
// One line per setting so a technician can see which limit a value broke.
FUNCTION SettingsAreValid : BOOL
VAR_INPUT
    cfg : ST_Settings;  // the settings to check (named cfg because S is a reserved word in CODESYS)
END_VAR
VAR
    ok  : BOOL;  // stays TRUE until a value fails
    mfc : INT;   // MFC number 1-4 in the loop
END_VAR
ok := TRUE;
// --- vacuum ---
IF cfg.basePressure_mbar <= 0 OR cfg.basePressure_mbar > 100 THEN ok := FALSE; END_IF
IF cfg.crossoverPressure_mbar <= cfg.basePressure_mbar OR cfg.crossoverPressure_mbar > 1100 THEN ok := FALSE; END_IF
IF cfg.interlockPressure_mbar <= cfg.crossoverPressure_mbar OR cfg.interlockPressure_mbar > 1100 THEN ok := FALSE; END_IF
IF cfg.maxPressureWithGas_mbar <= 0 OR cfg.maxPressureWithGas_mbar > 100 THEN ok := FALSE; END_IF
IF cfg.pumpdownTimeout_s < 1 OR cfg.pumpdownTimeout_s > 3600 THEN ok := FALSE; END_IF
IF cfg.ventTimeout_s < 1 OR cfg.ventTimeout_s > 3600 THEN ok := FALSE; END_IF
IF cfg.overventTime_s < 0 OR cfg.overventTime_s > 120 THEN ok := FALSE; END_IF
IF cfg.purgeTime_s < 0 OR cfg.purgeTime_s > 3600 THEN ok := FALSE; END_IF
IF cfg.leakCheckTime_s < 10 OR cfg.leakCheckTime_s > 3600 THEN ok := FALSE; END_IF
IF cfg.leakAllowed_mbarPerMin <= 0 OR cfg.leakAllowed_mbarPerMin > 100 THEN ok := FALSE; END_IF
// --- gas and pressure (MFC 1-4 are identical, so they share one loop) ---
FOR mfc := 1 TO 4 DO
    IF cfg.mfcFullScale_sccm[mfc] <= 0 OR cfg.mfcFullScale_sccm[mfc] > 50000 THEN ok := FALSE; END_IF
    IF cfg.mfcAlarm_pct[mfc] <= 0 OR cfg.mfcAlarm_pct[mfc] > 100 THEN ok := FALSE; END_IF
    IF cfg.mfcAlarmDelay_s[mfc] < 0 OR cfg.mfcAlarmDelay_s[mfc] > 600 THEN ok := FALSE; END_IF
END_FOR
IF cfg.gasStabTime_s < 0 OR cfg.gasStabTime_s > 600 THEN ok := FALSE; END_IF
IF cfg.pressureStab_pct <= 0 OR cfg.pressureStab_pct > 100 THEN ok := FALSE; END_IF
IF cfg.pressureStabTime_s < 0 OR cfg.pressureStabTime_s > 600 THEN ok := FALSE; END_IF
IF cfg.pressureCtlType <> E_PressureCtlType.ASCII_T2BA AND cfg.pressureCtlType <> E_PressureCtlType.ANALOG THEN ok := FALSE; END_IF
IF cfg.pressureFullScale_mbar <= 0 OR cfg.pressureFullScale_mbar > 1100 THEN ok := FALSE; END_IF
// --- microwave power ---
IF cfg.powerStab_pct <= 0 OR cfg.powerStab_pct > 100 THEN ok := FALSE; END_IF
IF cfg.powerStabTime_s < 0 OR cfg.powerStabTime_s > 600 THEN ok := FALSE; END_IF
IF cfg.powerAlarm_pct <= 0 OR cfg.powerAlarm_pct > 100 THEN ok := FALSE; END_IF
IF cfg.powerAlarmDelay_s < 0 OR cfg.powerAlarmDelay_s > 600 THEN ok := FALSE; END_IF
// --- temperature ---
IF cfg.maxTemp_C <= 0 OR cfg.maxTemp_C > 300 THEN ok := FALSE; END_IF
// --- door ---
IF cfg.doorAlarmDelay_s < 1 OR cfg.doorAlarmDelay_s > 600 THEN ok := FALSE; END_IF
IF cfg.doorOpenJogSpeed < 1 OR cfg.doorCloseJogSpeed < 1 OR cfg.doorInitialCloseSpeed < 1 THEN ok := FALSE; END_IF
IF cfg.doorOpenJogAccel < 1 OR cfg.doorCloseJogAccel < 1 OR cfg.doorInitialCloseAccel < 1 THEN ok := FALSE; END_IF
IF cfg.doorOpenJogDecel < 1 OR cfg.doorCloseJogDecel < 1 OR cfg.doorInitialCloseDecel < 1 THEN ok := FALSE; END_IF
IF cfg.doorInitialClosePulses < 0 THEN ok := FALSE; END_IF
SettingsAreValid := ok;
END_FUNCTION

// Runs FIRST in the scan: takes in HMI buttons, watches the HMI heartbeat, saves settings.
PROGRAM HmiInput_PRG
VAR
    firstScanDone    : BOOL;  // FALSE only on the first scan after power-up or download
    lastHeartbeat    : UINT;  // heartbeat value seen on the previous scan
    heartbeatTimeout : TON;   // runs while the HMI heartbeat is not changing
END_VAR
VAR CONSTANT
    HEARTBEAT_TIMEOUT : TIME := T#5S;  // HMI counts up every second; 5 s without a change = HMI lost
END_VAR

// First scan: show the saved settings on the Settings screen
IF NOT firstScanDone THEN
    GVL_HMI.Set := GVL_Persist.settings;
    firstScanDone := TRUE;
END_IF

// Take this scan's button presses, then clear them on the HMI side
GVL_Buttons.pressed := GVL_HMI.Cmd;
GVL_HMI.Cmd.start := FALSE;
GVL_HMI.Cmd.stop := FALSE;
GVL_HMI.Cmd.stopAndVent := FALSE;
GVL_HMI.Cmd.abort := FALSE;
GVL_HMI.Cmd.reset := FALSE;
GVL_HMI.Cmd.hold := FALSE;
GVL_HMI.Cmd.unhold := FALSE;
GVL_HMI.Cmd.skipStep := FALSE;
GVL_HMI.Cmd.pumpdown := FALSE;
GVL_HMI.Cmd.vent := FALSE;
GVL_HMI.Cmd.doorOpen := FALSE;
GVL_HMI.Cmd.doorClose := FALSE;
GVL_HMI.Cmd.alarmAck := FALSE;
GVL_HMI.Cmd.alarmReset := FALSE;
GVL_HMI.Cmd.applySettings := FALSE;
// modeRequest and heartbeat are values, not buttons, so they are left alone

// HMI heartbeat: the HMI counts up every second; if it stops changing, the HMI is lost
heartbeatTimeout(IN := GVL_HMI.Cmd.heartbeat = lastHeartbeat, PT := HEARTBEAT_TIMEOUT);
lastHeartbeat := GVL_HMI.Cmd.heartbeat;
GVL_HMI.Sts.hmiCommOk := NOT heartbeatTimeout.Q;
GVL_HMI.Sts.heartbeatEcho := GVL_HMI.Cmd.heartbeat;
GVL_HMI.Sts.interfaceVersion := GVL_Const.HMI_INTERFACE_VERSION;

// Apply Settings button: save only if every value is in range
IF GVL_Buttons.pressed.applySettings THEN
    IF SettingsAreValid(GVL_HMI.Set) THEN
        GVL_Persist.settings := GVL_HMI.Set;
        GVL_HMI.Sts.lastResult := E_CmdResult.OK;
    ELSE
        GVL_HMI.Sts.lastResult := E_CmdResult.ERR_INVALID;
    END_IF
END_IF
END_PROGRAM

// Runs LAST in the scan: copies live machine values to GVL_HMI.Sts for the HMI screens.
PROGRAM HmiOutput_PRG
// --- pressure, temperature, endpoint ---
GVL_HMI.Sts.pressure_mbar := GVL.model.press_gauge.VALUE;
GVL_HMI.Sts.chamberTemp_C := GVL.model.tc_temp.VALUE;
GVL_HMI.Sts.endpointSignal := GVL.model.epd_signal.VALUE;
GVL_HMI.Sts.throttlePos_pct := GVL_Pressure.position_pct;

// --- gas, MFC 1-4 ---
GVL_HMI.Sts.mfcFlow_sccm[1] := GVL.model.mfc01.feedback.VALUE;
GVL_HMI.Sts.mfcFlow_sccm[2] := GVL.model.mfc02.feedback.VALUE;
GVL_HMI.Sts.mfcFlow_sccm[3] := GVL.model.mfc03.feedback.VALUE;
GVL_HMI.Sts.mfcFlow_sccm[4] := GVL.model.mfc04.feedback.VALUE;
GVL_HMI.Sts.mfcSp_sccm[1] := GVL.model.mfc01.setpoint.VALUE;
GVL_HMI.Sts.mfcSp_sccm[2] := GVL.model.mfc02.setpoint.VALUE;
GVL_HMI.Sts.mfcSp_sccm[3] := GVL.model.mfc03.setpoint.VALUE;
GVL_HMI.Sts.mfcSp_sccm[4] := GVL.model.mfc04.setpoint.VALUE;
GVL_HMI.Sts.mfcOn[1] := GVL.model.mfc01.enabled.ACTIVE;
GVL_HMI.Sts.mfcOn[2] := GVL.model.mfc02.enabled.ACTIVE;
GVL_HMI.Sts.mfcOn[3] := GVL.model.mfc03.enabled.ACTIVE;
GVL_HMI.Sts.mfcOn[4] := GVL.model.mfc04.enabled.ACTIVE;
GVL_HMI.Sts.mfcFault[1] := GVL.model.mfc01.faulted;
GVL_HMI.Sts.mfcFault[2] := GVL.model.mfc02.faulted;
GVL_HMI.Sts.mfcFault[3] := GVL.model.mfc03.faulted;
GVL_HMI.Sts.mfcFault[4] := GVL.model.mfc04.faulted;

// --- microwave ---
GVL_HMI.Sts.powerSp_W := GVL.model.ps_setpt.VALUE;
GVL_HMI.Sts.forwardPower_W := GVL.model.ps_feedback.VALUE;
GVL_HMI.Sts.plasmaOn := GVL.model.ps_enable.ACTIVE;

// --- valves, switches, door ---
GVL_HMI.Sts.vacuumValveOpen := GVL.model.vac_valve.ACTIVE;
GVL_HMI.Sts.ventValveOpen := GVL.model.vent_valve.ACTIVE;
GVL_HMI.Sts.atAtmosphere := GVL.model.atm_switch.ACTIVE;
GVL_HMI.Sts.safetyOk := GVL.model.safety_relay_ok.ACTIVE;
GVL_HMI.Sts.doorClosed := GVL.model.door_switch.ACTIVE;
GVL_HMI.Sts.doorOpen := GVL.model.door_open_switch.ACTIVE;

// --- light tower mirror ---
GVL_HMI.Sts.lightGreen := GVL.model.light_green.ACTIVE;
GVL_HMI.Sts.lightAmber := GVL.model.light_amber.ACTIVE;
GVL_HMI.Sts.lightRed := GVL.model.light_red.ACTIVE;
END_PROGRAM
