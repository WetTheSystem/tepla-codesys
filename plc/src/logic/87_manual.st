// Manual screen (GVL_HMI.Manual): hand control of valves, gas, microwave and pressure control.
// Only in Manual or Maintenance mode with no recipe running. Every interlock still applies.
// Valves and gas use Thomas's own doC manual mode (pb_manual / pb_menable / pb_mdisable / pb_auto).
// The microwave and pressure control are run through their modules, so they keep their checks.
// The throttle and door buttons are handled in Pressure_PRG and Door_PRG.

// One manual device on the HMI, linked to its doC (Thomas's digital output).
// Rockwell analogy: like the HMI faceplate buttons of an AOI in Program/Operator mode.
FUNCTION_BLOCK ManualDevice_FB
VAR_INPUT
    allowed : BOOL;         // manual control is permitted right now
END_VAR
VAR_IN_OUT
    doc     : doC;          // the output being controlled
    hmi     : ST_HmiDevice; // its buttons and lamps on the Manual screen
END_VAR

// Manual permission: doC_fxn puts the device back in auto when this goes FALSE
doc.manual_perm := allowed;

// Buttons: pass them to doC_fxn, which acts on them and clears them
IF hmi.pbManual AND allowed THEN doc.pb_manual := TRUE; END_IF
IF hmi.pbAuto THEN doc.pb_auto := TRUE; END_IF
IF hmi.pbOn AND allowed THEN doc.pb_menable := TRUE; END_IF
IF hmi.pbOff THEN doc.pb_mdisable := TRUE; END_IF
hmi.pbManual := FALSE;
hmi.pbAuto := FALSE;
hmi.pbOn := FALSE;
hmi.pbOff := FALSE;

// In manual, the On/Off button is the request (bit 0); the interlocks (bits 1 and up) still decide
IF doc.mode = 2 THEN
    doc.permissives.0 := doc.manual_enable;
END_IF

// Lamps
hmi.inManual := doc.mode = 2;
hmi.isOn := doc.ACTIVE;
hmi.manualAllowed := allowed;
END_FUNCTION_BLOCK

PROGRAM ManualControl_PRG
VAR
    allowed        : BOOL;   // Manual or Maintenance mode and no recipe running
    wasAllowed     : BOOL;   // allowed on the previous scan
    vacuumValve    : ManualDevice_FB;  // roughing valve
    ventValve      : ManualDevice_FB;  // vent valve
    mfc1           : ManualDevice_FB;  // gas 1 valve
    mfc2           : ManualDevice_FB;  // gas 2 valve
    mfc3           : ManualDevice_FB;  // gas 3 valve
    mfc4           : ManualDevice_FB;  // gas 4 valve
END_VAR
VAR CONSTANT
    MAX_POWER_W : REAL := 1000;  // microwave generator maximum
END_VAR

allowed := GVL_Unit.mode <> E_UnitMode.AUTO AND GVL_Unit.mode <> E_UnitMode.NONE
       AND (GVL_Unit.state = E_UnitState.STOPPED OR GVL_Unit.state = E_UnitState.IDLE
         OR GVL_Unit.state = E_UnitState.ABORTED OR GVL_Unit.state = E_UnitState.COMPLETE);

// ---------- valves and gas: Thomas's doC manual mode ----------
vacuumValve(allowed := allowed, doc := GVL.model.vac_valve, hmi := GVL_HMI.Manual.vacuumValve);
ventValve(allowed := allowed, doc := GVL.model.vent_valve, hmi := GVL_HMI.Manual.ventValve);
mfc1(allowed := allowed, doc := GVL.model.mfc01.enabled, hmi := GVL_HMI.Manual.mfc1);
mfc2(allowed := allowed, doc := GVL.model.mfc02.enabled, hmi := GVL_HMI.Manual.mfc2);
mfc3(allowed := allowed, doc := GVL.model.mfc03.enabled, hmi := GVL_HMI.Manual.mfc3);
mfc4(allowed := allowed, doc := GVL.model.mfc04.enabled, hmi := GVL_HMI.Manual.mfc4);

// Gas flow in manual: the manual setpoint while on (limited to the MFC's range), 0 while off
IF GVL.model.mfc01.enabled.mode = 2 AND GVL.model.mfc01.enabled.manual_enable THEN
    GVL.model.mfc01.setpoint.VALUE := LIMIT(0, GVL_HMI.Manual.mfcSp_sccm[1], GVL_Persist.settings.mfcFullScale_sccm[1]);
ELSIF GVL.model.mfc01.enabled.mode = 2 THEN
    GVL.model.mfc01.setpoint.VALUE := 0;   // in manual but switched off: no setpoint left behind
END_IF
IF GVL.model.mfc02.enabled.mode = 2 AND GVL.model.mfc02.enabled.manual_enable THEN
    GVL.model.mfc02.setpoint.VALUE := LIMIT(0, GVL_HMI.Manual.mfcSp_sccm[2], GVL_Persist.settings.mfcFullScale_sccm[2]);
ELSIF GVL.model.mfc02.enabled.mode = 2 THEN
    GVL.model.mfc02.setpoint.VALUE := 0;   // in manual but switched off: no setpoint left behind
END_IF
IF GVL.model.mfc03.enabled.mode = 2 AND GVL.model.mfc03.enabled.manual_enable THEN
    GVL.model.mfc03.setpoint.VALUE := LIMIT(0, GVL_HMI.Manual.mfcSp_sccm[3], GVL_Persist.settings.mfcFullScale_sccm[3]);
ELSIF GVL.model.mfc03.enabled.mode = 2 THEN
    GVL.model.mfc03.setpoint.VALUE := 0;   // in manual but switched off: no setpoint left behind
END_IF
IF GVL.model.mfc04.enabled.mode = 2 AND GVL.model.mfc04.enabled.manual_enable THEN
    GVL.model.mfc04.setpoint.VALUE := LIMIT(0, GVL_HMI.Manual.mfcSp_sccm[4], GVL_Persist.settings.mfcFullScale_sccm[4]);
ELSIF GVL.model.mfc04.enabled.mode = 2 THEN
    GVL.model.mfc04.setpoint.VALUE := 0;   // in manual but switched off: no setpoint left behind
END_IF

// ---------- microwave: On/Off through Microwave_PRG (keeps its stability checks) ----------
IF allowed AND GVL_HMI.Manual.microwave.pbOn THEN
    GVL_Microwave.command := E_MicrowaveCommand.ON;
END_IF
IF GVL_HMI.Manual.microwave.pbOff THEN
    GVL_Microwave.command := E_MicrowaveCommand.OFF;
END_IF
IF allowed THEN
    GVL_Microwave.power_W := LIMIT(0, GVL_HMI.Manual.powerSp_W, MAX_POWER_W);  // follows the screen while on
END_IF
GVL_HMI.Manual.microwave.inManual := allowed;
GVL_HMI.Manual.microwave.isOn := GVL.model.ps_enable.ACTIVE;
GVL_HMI.Manual.microwave.manualAllowed := allowed;

// ---------- pressure control: On = control at the manual setpoint, Off = throttle fully open ----------
IF allowed THEN
    GVL_Pressure.setpoint_mbar := GVL_HMI.Manual.pressureSp_mbar;  // Pressure_PRG sends it when it changes
END_IF
IF allowed AND GVL_HMI.Manual.pressureControl.pbOn THEN
    GVL_Pressure.command := E_PressureCommand.CONTROL;
END_IF
IF GVL_HMI.Manual.pressureControl.pbOff THEN
    GVL_Pressure.command := E_PressureCommand.OPEN;
END_IF
GVL_HMI.Manual.pressureControl.inManual := allowed;
GVL_HMI.Manual.pressureControl.isOn := GVL_Pressure.controlling;
GVL_HMI.Manual.pressureControl.manualAllowed := allowed;

// Clear the module buttons (the doC devices clear their own in ManualDevice_FB)
GVL_HMI.Manual.microwave.pbOn := FALSE;
GVL_HMI.Manual.microwave.pbOff := FALSE;
GVL_HMI.Manual.microwave.pbManual := FALSE;
GVL_HMI.Manual.microwave.pbAuto := FALSE;
GVL_HMI.Manual.pressureControl.pbOn := FALSE;
GVL_HMI.Manual.pressureControl.pbOff := FALSE;
GVL_HMI.Manual.pressureControl.pbManual := FALSE;
GVL_HMI.Manual.pressureControl.pbAuto := FALSE;

// Leaving manual (mode change or an abort): microwave off, throttle open, gas setpoints 0
IF wasAllowed AND NOT allowed THEN
    GVL_Microwave.command := E_MicrowaveCommand.OFF;
    GVL_Pressure.command := E_PressureCommand.OPEN;
    GVL.model.mfc01.setpoint.VALUE := 0;   // no manual gas setpoint left behind
    GVL.model.mfc02.setpoint.VALUE := 0;
    GVL.model.mfc03.setpoint.VALUE := 0;
    GVL.model.mfc04.setpoint.VALUE := 0;
END_IF
wasAllowed := allowed;
END_PROGRAM
