// Device setup: runs once after power-up or download and fills in Thomas's device structs.
// This is the one place to change a device's name, interlock mask or scaling.
// Online edits to these values work until the next restart or Apply Settings; to keep a change, change it here.
// Scaling follows the original Rockwell Analog Settings screen (docs/original_scaling.md).
PROGRAM DeviceSetup_PRG
VAR
    done : BOOL;  // TRUE after the first scan; setup does not run again
END_VAR
VAR CONSTANT
    // Count ranges of the new Productivity2000 cards. NOT IN THE CODESYS DEVICE FILES:
    // confirm on the real hardware (apply 0 V and 10 V, read the channel) and correct here.
    AI_COUNTS_AT_10V : REAL := 65535;  // P2-08AD-2 voltage input, ASSUMED 16-bit 0-10 V
    AO_COUNTS_AT_10V : REAL := 65535;  // P2-08DA-2 voltage output, ASSUMED 16-bit 0-10 V
    AI_COUNTS_AT_20MA : REAL := 65535; // P2-04AD on its 0-20 mA range, ASSUMED 16-bit
END_VAR

IF NOT done OR GVL_Buttons.pressed.applySettings THEN  // again after Apply Settings, so new ranges take effect

    // ---------- digital inputs: present; polarity TRUE = the wire is on when the condition is NOT met ----------
    GVL.model.door_switch.Name := 'Door closed switch';
    GVL.model.door_switch.present := TRUE;
    GVL.model.door_switch.mode := 1;                          // auto
    GVL.model.door_switch.polarity := TRUE;               // input is "door not closed" (old: closed = NOT input)
    GVL.model.atm_switch.Name := 'Atmosphere switch';
    GVL.model.atm_switch.present := TRUE;
    GVL.model.atm_switch.mode := 1;                          // auto
    GVL.model.door_open_switch.Name := 'Door open switch';
    GVL.model.door_open_switch.present := TRUE;
    GVL.model.door_open_switch.mode := 1;                          // auto
    GVL.model.door_open_switch.polarity := TRUE;          // input is "door not open" (old: open = NOT input)
    GVL.model.door_drive_error.Name := 'Door drive error';
    GVL.model.door_drive_error.present := TRUE;
    GVL.model.door_drive_error.mode := 1;                          // auto
    GVL.model.microwave_alarm.Name := 'Microwave generator alarm';
    GVL.model.microwave_alarm.present := TRUE;
    GVL.model.microwave_alarm.mode := 1;                          // auto
    GVL.model.safety_relay_ok.Name := 'Safety relay OK';
    GVL.model.safety_relay_ok.present := TRUE;
    GVL.model.safety_relay_ok.mode := 1;                          // auto

    // ---------- digital outputs: present and interlock mask ----------
    // Mask bits: .0 = request from sequence or manual screen, .1 and up = interlocks in Interlocks_PRG
    GVL.model.vac_valve.Name := 'Roughing valve';
    GVL.model.vac_valve.present := TRUE;
    GVL.model.vac_valve.permissive_mask := 2#11;          // .0 request, .1 vent valve closed

    GVL.model.vent_valve.Name := 'Vent valve';
    GVL.model.vent_valve.present := TRUE;
    GVL.model.vent_valve.permissive_mask := 2#111;        // .0 request, .1 roughing valve closed, .2 gas off

    GVL.model.ps_enable.Name := 'Microwave enable';
    GVL.model.ps_enable.present := TRUE;
    GVL.model.ps_enable.permissive_mask := 2#11_1111;     // .0 request, .1 safety relay, .2 door closed,
                                                          // .3 under vacuum, .4 gas on, .5 no ABORT alarm
    GVL.model.throttle_enable.Name := 'Throttle valve enable';
    GVL.model.throttle_enable.present := GVL_Persist.settings.pressureCtlType = E_PressureCtlType.ANALOG;
    GVL.model.throttle_enable.permissive_mask := 2#1;     // .0 request

    GVL.model.door_goopen.present := FALSE;               // old plain door output, not used with the stepper

    GVL.model.light_green.Name := 'Light tower green';
    GVL.model.light_green.present := TRUE;
    GVL.model.light_green.permissive_mask := 2#1;
    GVL.model.light_amber.Name := 'Light tower amber';
    GVL.model.light_amber.present := TRUE;
    GVL.model.light_amber.permissive_mask := 2#1;
    GVL.model.light_red.Name := 'Light tower red';
    GVL.model.light_red.present := TRUE;
    GVL.model.light_red.permissive_mask := 2#1;
    GVL.model.horn.Name := 'Alarm horn';
    GVL.model.horn.present := TRUE;
    GVL.model.horn.permissive_mask := 2#1;

    // ---------- MFC 1-4: 0-5 V signal = 0 to full scale sccm (old screen: 0-5250 counts) ----------
    // Gas valve mask: .0 request, .1 under vacuum, .2 atmosphere switch off, .3 not venting
    GVL.model.mfc01.present := TRUE;
    GVL.model.mfc01.full_name := GVL_Persist.settings.gasName[1];
    GVL.model.mfc01.enabled.present := TRUE;
    GVL.model.mfc01.enabled.permissive_mask := 2#1111;
    GVL.model.mfc01.id := 1;                            // used for forbidden gas pairs (none set)
    GVL.model.mfc01.in_valve.present := TRUE;            // gas valve before the MFC
    GVL.model.mfc01.in_valve.permissive_mask := 2#1;     // .0 set by mfC_fxn when the MFC is enabled
    GVL.model.mfc01.out_valve.present := TRUE;           // gas valve after the MFC
    GVL.model.mfc01.out_valve.permissive_mask := 2#1;
    GVL.model.mfc01.allowed_variance := GVL_Persist.settings.mfcAlarm_pct[1];          // flow tolerance, %
    GVL.model.mfc01.fault_timeout := REAL_TO_DINT(GVL_Persist.settings.mfcAlarmDelay_s[1] * 1000); // ms out of tolerance = fault
    GVL.model.mfc01.feedback.present := TRUE;
    GVL.model.mfc01.feedback.mode := 1;                   // auto
    GVL.model.mfc01.feedback.raw_min := 0;
    GVL.model.mfc01.feedback.raw_max := AI_COUNTS_AT_10V / 2;   // 5 V
    GVL.model.mfc01.feedback.scaled_min := 0;
    GVL.model.mfc01.feedback.scaled_max := GVL_Persist.settings.mfcFullScale_sccm[1];
    GVL.model.mfc01.feedback.value_min := 0;
    GVL.model.mfc01.feedback.value_max := GVL_Persist.settings.mfcFullScale_sccm[1];
    GVL.model.mfc01.setpoint.present := TRUE;
    GVL.model.mfc01.setpoint.mode := 1;
    GVL.model.mfc01.setpoint.raw_min := 0;                // setpoint: sccm in, counts out
    GVL.model.mfc01.setpoint.raw_max := GVL_Persist.settings.mfcFullScale_sccm[1];
    GVL.model.mfc01.setpoint.scaled_min := 0;
    GVL.model.mfc01.setpoint.scaled_max := AO_COUNTS_AT_10V / 2; // 5 V
    GVL.model.mfc01.setpoint.value_min := 0;
    GVL.model.mfc01.setpoint.value_max := GVL_Persist.settings.mfcFullScale_sccm[1];

    GVL.model.mfc02.present := TRUE;
    GVL.model.mfc02.full_name := GVL_Persist.settings.gasName[2];
    GVL.model.mfc02.enabled.present := TRUE;
    GVL.model.mfc02.enabled.permissive_mask := 2#1111;
    GVL.model.mfc02.id := 2;                            // used for forbidden gas pairs (none set)
    GVL.model.mfc02.in_valve.present := TRUE;            // gas valve before the MFC
    GVL.model.mfc02.in_valve.permissive_mask := 2#1;     // .0 set by mfC_fxn when the MFC is enabled
    GVL.model.mfc02.out_valve.present := TRUE;           // gas valve after the MFC
    GVL.model.mfc02.out_valve.permissive_mask := 2#1;
    GVL.model.mfc02.allowed_variance := GVL_Persist.settings.mfcAlarm_pct[2];          // flow tolerance, %
    GVL.model.mfc02.fault_timeout := REAL_TO_DINT(GVL_Persist.settings.mfcAlarmDelay_s[2] * 1000); // ms out of tolerance = fault
    GVL.model.mfc02.feedback.present := TRUE;
    GVL.model.mfc02.feedback.mode := 1;
    GVL.model.mfc02.feedback.raw_min := 0;
    GVL.model.mfc02.feedback.raw_max := AI_COUNTS_AT_10V / 2;
    GVL.model.mfc02.feedback.scaled_min := 0;
    GVL.model.mfc02.feedback.scaled_max := GVL_Persist.settings.mfcFullScale_sccm[2];
    GVL.model.mfc02.feedback.value_min := 0;
    GVL.model.mfc02.feedback.value_max := GVL_Persist.settings.mfcFullScale_sccm[2];
    GVL.model.mfc02.setpoint.present := TRUE;
    GVL.model.mfc02.setpoint.mode := 1;
    GVL.model.mfc02.setpoint.raw_min := 0;
    GVL.model.mfc02.setpoint.raw_max := GVL_Persist.settings.mfcFullScale_sccm[2];
    GVL.model.mfc02.setpoint.scaled_min := 0;
    GVL.model.mfc02.setpoint.scaled_max := AO_COUNTS_AT_10V / 2;
    GVL.model.mfc02.setpoint.value_min := 0;
    GVL.model.mfc02.setpoint.value_max := GVL_Persist.settings.mfcFullScale_sccm[2];

    GVL.model.mfc03.present := TRUE;
    GVL.model.mfc03.full_name := GVL_Persist.settings.gasName[3];
    GVL.model.mfc03.enabled.present := TRUE;
    GVL.model.mfc03.enabled.permissive_mask := 2#1111;
    GVL.model.mfc03.id := 3;                            // used for forbidden gas pairs (none set)
    GVL.model.mfc03.in_valve.present := TRUE;            // gas valve before the MFC
    GVL.model.mfc03.in_valve.permissive_mask := 2#1;     // .0 set by mfC_fxn when the MFC is enabled
    GVL.model.mfc03.out_valve.present := TRUE;           // gas valve after the MFC
    GVL.model.mfc03.out_valve.permissive_mask := 2#1;
    GVL.model.mfc03.allowed_variance := GVL_Persist.settings.mfcAlarm_pct[3];          // flow tolerance, %
    GVL.model.mfc03.fault_timeout := REAL_TO_DINT(GVL_Persist.settings.mfcAlarmDelay_s[3] * 1000); // ms out of tolerance = fault
    GVL.model.mfc03.feedback.present := TRUE;
    GVL.model.mfc03.feedback.mode := 1;
    GVL.model.mfc03.feedback.raw_min := 0;
    GVL.model.mfc03.feedback.raw_max := AI_COUNTS_AT_10V / 2;
    GVL.model.mfc03.feedback.scaled_min := 0;
    GVL.model.mfc03.feedback.scaled_max := GVL_Persist.settings.mfcFullScale_sccm[3];
    GVL.model.mfc03.feedback.value_min := 0;
    GVL.model.mfc03.feedback.value_max := GVL_Persist.settings.mfcFullScale_sccm[3];
    GVL.model.mfc03.setpoint.present := TRUE;
    GVL.model.mfc03.setpoint.mode := 1;
    GVL.model.mfc03.setpoint.raw_min := 0;
    GVL.model.mfc03.setpoint.raw_max := GVL_Persist.settings.mfcFullScale_sccm[3];
    GVL.model.mfc03.setpoint.scaled_min := 0;
    GVL.model.mfc03.setpoint.scaled_max := AO_COUNTS_AT_10V / 2;
    GVL.model.mfc03.setpoint.value_min := 0;
    GVL.model.mfc03.setpoint.value_max := GVL_Persist.settings.mfcFullScale_sccm[3];

    GVL.model.mfc04.present := TRUE;
    GVL.model.mfc04.full_name := GVL_Persist.settings.gasName[4];
    GVL.model.mfc04.enabled.present := TRUE;
    GVL.model.mfc04.enabled.permissive_mask := 2#1111;
    GVL.model.mfc04.id := 4;                            // used for forbidden gas pairs (none set)
    GVL.model.mfc04.in_valve.present := TRUE;            // gas valve before the MFC
    GVL.model.mfc04.in_valve.permissive_mask := 2#1;     // .0 set by mfC_fxn when the MFC is enabled
    GVL.model.mfc04.out_valve.present := TRUE;           // gas valve after the MFC
    GVL.model.mfc04.out_valve.permissive_mask := 2#1;
    GVL.model.mfc04.allowed_variance := GVL_Persist.settings.mfcAlarm_pct[4];          // flow tolerance, %
    GVL.model.mfc04.fault_timeout := REAL_TO_DINT(GVL_Persist.settings.mfcAlarmDelay_s[4] * 1000); // ms out of tolerance = fault
    GVL.model.mfc04.feedback.present := TRUE;
    GVL.model.mfc04.feedback.mode := 1;
    GVL.model.mfc04.feedback.raw_min := 0;
    GVL.model.mfc04.feedback.raw_max := AI_COUNTS_AT_10V / 2;
    GVL.model.mfc04.feedback.scaled_min := 0;
    GVL.model.mfc04.feedback.scaled_max := GVL_Persist.settings.mfcFullScale_sccm[4];
    GVL.model.mfc04.feedback.value_min := 0;
    GVL.model.mfc04.feedback.value_max := GVL_Persist.settings.mfcFullScale_sccm[4];
    GVL.model.mfc04.setpoint.present := TRUE;
    GVL.model.mfc04.setpoint.mode := 1;
    GVL.model.mfc04.setpoint.raw_min := 0;
    GVL.model.mfc04.setpoint.raw_max := GVL_Persist.settings.mfcFullScale_sccm[4];
    GVL.model.mfc04.setpoint.scaled_min := 0;
    GVL.model.mfc04.setpoint.scaled_max := AO_COUNTS_AT_10V / 2;
    GVL.model.mfc04.setpoint.value_min := 0;
    GVL.model.mfc04.setpoint.value_max := GVL_Persist.settings.mfcFullScale_sccm[4];

    // ---------- microwave power: 0-10 V = 0-1000 W (old screen: 0-10500 counts) ----------
    GVL.model.ps_feedback.Name := 'Microwave forward power';
    GVL.model.ps_feedback.present := TRUE;
    GVL.model.ps_feedback.mode := 1;
    GVL.model.ps_feedback.raw_min := 0;
    GVL.model.ps_feedback.raw_max := AI_COUNTS_AT_10V;
    GVL.model.ps_feedback.scaled_min := 0;
    GVL.model.ps_feedback.scaled_max := 1000;
    GVL.model.ps_feedback.value_min := 0;
    GVL.model.ps_feedback.value_max := 1000;
    GVL.model.ps_setpt.Name := 'Microwave power setpoint';
    GVL.model.ps_setpt.present := TRUE;
    GVL.model.ps_setpt.mode := 1;
    GVL.model.ps_setpt.raw_min := 0;                      // setpoint: W in, counts out
    GVL.model.ps_setpt.raw_max := 1000;
    GVL.model.ps_setpt.scaled_min := 0;
    GVL.model.ps_setpt.scaled_max := AO_COUNTS_AT_10V;
    GVL.model.ps_setpt.value_min := 0;
    GVL.model.ps_setpt.value_max := 1000;

    // ---------- chamber pressure: 0-10 V = 0 to full scale mbar (old screen: 0-10500 = 0-10) ----------
    GVL.model.press_gauge.Name := 'Chamber pressure';
    GVL.model.press_gauge.present := TRUE;
    GVL.model.press_gauge.mode := 1;
    GVL.model.press_gauge.raw_min := 0;
    GVL.model.press_gauge.raw_max := AI_COUNTS_AT_10V;
    GVL.model.press_gauge.scaled_min := 0;
    GVL.model.press_gauge.scaled_max := GVL_Persist.settings.pressureFullScale_mbar;
    GVL.model.press_gauge.value_min := 0;
    GVL.model.press_gauge.value_max := GVL_Persist.settings.pressureFullScale_mbar;

    // ---------- chamber temperature: 4-20 mA = 0-300 C, read on the P2-04AD 0-20 mA range ----------
    // (old screen: 3400-21000 counts; 4 mA is 20 % of the 0-20 mA span)
    GVL.model.tc_temp.Name := 'Chamber temperature';
    GVL.model.tc_temp.present := TRUE;
    GVL.model.tc_temp.mode := 1;
    GVL.model.tc_temp.raw_min := AI_COUNTS_AT_20MA * 0.2;  // 4 mA
    GVL.model.tc_temp.raw_max := AI_COUNTS_AT_20MA;        // 20 mA
    GVL.model.tc_temp.scaled_min := 0;
    GVL.model.tc_temp.scaled_max := 300;
    GVL.model.tc_temp.value_min := 0;
    GVL.model.tc_temp.value_max := 300;

    // ---------- endpoint detector: 0-10 V = 0-100 % (old screen: 0-10500) ----------
    GVL.model.epd_signal.Name := 'Endpoint signal';
    GVL.model.epd_signal.present := TRUE;
    GVL.model.epd_signal.mode := 1;
    GVL.model.epd_signal.raw_min := 0;
    GVL.model.epd_signal.raw_max := AI_COUNTS_AT_10V;
    GVL.model.epd_signal.scaled_min := 0;
    GVL.model.epd_signal.scaled_max := 100;
    GVL.model.epd_signal.value_min := 0;
    GVL.model.epd_signal.value_max := 100;

    // ---------- analog pressure controller (only when Settings say ANALOG) ----------
    // Setpoint out: 0-10 V = 0 to full scale mbar. Position in: 0-10 V = 0-100 % open.
    // Not on the old screen (the old machine used the T2BA over RS-232). Check against the controller manual.
    GVL.model.throttle_pos.Name := 'Throttle valve position';
    GVL.model.throttle_pos.present := GVL_Persist.settings.pressureCtlType = E_PressureCtlType.ANALOG;
    GVL.model.throttle_pos.mode := 1;
    GVL.model.throttle_pos.raw_min := 0;
    GVL.model.throttle_pos.raw_max := AI_COUNTS_AT_10V;
    GVL.model.throttle_pos.scaled_min := 0;
    GVL.model.throttle_pos.scaled_max := 100;
    GVL.model.throttle_pos.value_min := 0;
    GVL.model.throttle_pos.value_max := 100;
    GVL.model.throttle_setpt.Name := 'Pressure controller setpoint';
    GVL.model.throttle_setpt.present := GVL_Persist.settings.pressureCtlType = E_PressureCtlType.ANALOG;
    GVL.model.throttle_setpt.mode := 1;
    GVL.model.throttle_setpt.raw_min := 0;                // setpoint: mbar in, counts out
    GVL.model.throttle_setpt.raw_max := GVL_Persist.settings.pressureFullScale_mbar;
    GVL.model.throttle_setpt.scaled_min := 0;
    GVL.model.throttle_setpt.scaled_max := AO_COUNTS_AT_10V;
    GVL.model.throttle_setpt.value_min := 0;
    GVL.model.throttle_setpt.value_max := GVL_Persist.settings.pressureFullScale_mbar;

    done := TRUE;
END_IF
END_PROGRAM
