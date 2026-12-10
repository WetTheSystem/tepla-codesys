// Simulated chamber for testing on the CODESYS soft PLC or a bench PLC with nothing wired.
// When GVL_Sim.enabled is TRUE, SimChamber_PRG writes the INPUT images (GVL.local_di/ai...) and the
// door drive status (GVL_Door.fromDrive) from what the OUTPUT images ask for, so the whole program,
// including Thomas's IO layer and scaling, runs as if the machine were there.
// It must be called FIRST in MainTask (before model_PRG reads the inputs).
// NEVER enable it on the real machine: it overwrites the real inputs.

{attribute 'qualified_only'}
VAR_GLOBAL
    enabled          : BOOL;               // TRUE = simulate the machine (test benches only)
    pressure_mbar    : REAL := 1013;       // simulated true chamber pressure (the gauge only reads up to its full scale)
    doorPosition     : REAL := 150000;     // simulated door position in drive steps (0 = fully open)
    safetyRelayOk    : BOOL := TRUE;       // set FALSE to test the safety relay alarm
    microwaveAlarm   : BOOL;               // set TRUE to test the microwave generator alarm
    doorDriveError   : BOOL;               // set TRUE to test the door drive error input
    leakRate_mbarPerMin : REAL := 0.02;    // pressure rise with both valves closed (leak-up test)
    mfcFlowScale_pct : REAL := 100;        // simulated flow as % of setpoint (set 50 to test an MFC flow fault)
END_VAR
// object: GVL_Sim

// Straight-line scaling: converts x from the range fromMin..fromMax to toMin..toMax.
FUNCTION SimScale : REAL
VAR_INPUT
    x       : REAL;  // value to convert
    fromMin : REAL;  // input range low end
    fromMax : REAL;  // input range high end
    toMin   : REAL;  // output range low end
    toMax   : REAL;  // output range high end
END_VAR
IF fromMax = fromMin THEN
    SimScale := toMin;
ELSE
    SimScale := (x - fromMin) * (toMax - toMin) / (fromMax - fromMin) + toMin;
END_IF
END_FUNCTION

// Engineering value to analog input counts for one aiC (uses that input's own scaling), 0-65535.
FUNCTION SimCounts : DINT
VAR_INPUT
    value      : REAL;  // engineering value the sensor should show
    rawMin     : REAL;  // aiC.raw_min
    rawMax     : REAL;  // aiC.raw_max
    scaledMin  : REAL;  // aiC.scaled_min
    scaledMax  : REAL;  // aiC.scaled_max
END_VAR
VAR
    counts : REAL;      // counts before limiting to the card's range
END_VAR
counts := SimScale(value, scaledMin, scaledMax, rawMin, rawMax);
SimCounts := REAL_TO_DINT(LIMIT(0, counts, 65535));
END_FUNCTION

// Fake AMCI SD4840E2 door drive: answers GVL_Door.toDrive like the real drive does (only the parts
// Door_PRG uses: config mirror, command mode, jog, relative move, hold, stop, heartbeat).
PROGRAM SimDoorDrive_PRG
VAR_INPUT
    scanTime_s    : REAL;      // seconds since the last scan
END_VAR
VAR
    dt_s          : REAL;      // scan time in seconds
    position_steps : DINT;     // door position as a whole number of steps
    status0       : WORD;      // status word 0 being built
    status1       : WORD;      // status word 1 being built
    command       : WORD;      // command word 0 from Door_PRG
    lastCommand   : WORD;      // command word 0 on the previous scan
    speed_steps_s : REAL;      // speed asked for, steps per second
    target        : REAL;      // relative move: where the move ends
    moveActive    : BOOL;      // relative move running
    moveComplete  : BOOL;      // relative move reached its target
    movingCw      : BOOL;      // door moving CW (closing)
    movingCcw     : BOOL;      // door moving CCW (opening)
    heartbeat     : TON;       // toggles the heartbeat bit every 0.5 s
    heartbeatBit  : BOOL;      // heartbeat bit value
END_VAR
VAR CONSTANT
    CLOSED_POSITION : REAL := 150000;  // door closed switch makes here
    OPEN_POSITION   : REAL := 0;       // door open switch makes here
END_VAR

dt_s := scanTime_s;
command := GVL_Door.toDrive[0];
speed_steps_s := WORD_TO_REAL(GVL_Door.toDrive[4]) * 1000 + WORD_TO_REAL(GVL_Door.toDrive[5]);

IF command.15 THEN
    // Configuration mode: the drive mirrors config word 0 back when it accepts it
    GVL_Door.fromDrive[0] := command;
    GVL_Door.fromDrive[1] := 0;
    movingCw := FALSE;
    movingCcw := FALSE;
    moveActive := FALSE;
ELSE
    // Command mode. A relative move starts on the 0 -> 1 change of its bit
    IF command.1 AND NOT lastCommand.1 THEN
        target := GVL_Sim.doorPosition + DINT_TO_REAL(AmciJoin(GVL_Door.toDrive[2], GVL_Door.toDrive[3]));
        moveActive := TRUE;
        moveComplete := FALSE;
    END_IF
    IF command.2 OR command.4 THEN
        moveActive := FALSE;          // hold or immediate stop ends a move
    END_IF
    IF command.7 OR command.8 THEN
        moveComplete := FALSE;
    END_IF
    movingCw := command.7 OR (moveActive AND target > GVL_Sim.doorPosition);
    movingCcw := command.8 OR (moveActive AND target < GVL_Sim.doorPosition);
    IF movingCw THEN
        GVL_Sim.doorPosition := GVL_Sim.doorPosition + speed_steps_s * dt_s;
        IF moveActive AND GVL_Sim.doorPosition >= target THEN
            GVL_Sim.doorPosition := target;
            moveActive := FALSE;
            moveComplete := TRUE;
        END_IF
    ELSIF movingCcw THEN
        GVL_Sim.doorPosition := GVL_Sim.doorPosition - speed_steps_s * dt_s;
        IF moveActive AND GVL_Sim.doorPosition <= target THEN
            GVL_Sim.doorPosition := target;
            moveActive := FALSE;
            moveComplete := TRUE;
        END_IF
    END_IF
    // Mechanical end stops
    GVL_Sim.doorPosition := LIMIT(OPEN_POSITION - 5000, GVL_Sim.doorPosition, CLOSED_POSITION + 5000);

    status0 := 0;
    status0.14 := TRUE;                                   // module OK
    status0.0 := movingCw;
    status0.1 := movingCcw;
    status0.3 := NOT movingCw AND NOT movingCcw;          // stopped
    status0.7 := moveComplete;
    heartbeat(IN := NOT heartbeat.Q, PT := T#500MS);
    IF heartbeat.Q THEN
        heartbeatBit := NOT heartbeatBit;
    END_IF
    status1 := 0;
    status1.11 := heartbeatBit;
    GVL_Door.fromDrive[0] := status0;
    GVL_Door.fromDrive[1] := status1;
    position_steps := REAL_TO_DINT(ABS(GVL_Sim.doorPosition));
    GVL_Door.fromDrive[2] := DINT_TO_WORD(position_steps / 1000);    // position, thousands
    GVL_Door.fromDrive[3] := DINT_TO_WORD(position_steps MOD 1000);  // position, units
END_IF
lastCommand := command;
END_PROGRAM

// The simulated chamber: pressure, gas flows, microwave power, endpoint signal and switches.
PROGRAM SimChamber_PRG
VAR
    lastTime        : TIME;    // TIME() on the previous scan
    firstScanDone   : BOOL;    // scan time is known from the second scan on
    dt_s            : REAL;    // seconds since the last scan
    vacValveOpen    : BOOL;    // roughing valve output is on
    ventValveOpen   : BOOL;    // vent valve output is on
    throttleOn      : BOOL;    // analog throttle controller enabled
    plasmaOn        : BOOL;    // microwave generator enabled
    flow_sccm       : ARRAY[1..4] OF REAL;  // simulated MFC 1-4 flow
    totalFlow_sccm  : REAL;    // sum of the four flows
    target_mbar     : REAL;    // pressure the chamber is heading for
    epd             : REAL := 80;  // simulated endpoint detector signal (falls while etching)
    power_W         : REAL;    // simulated forward power
    throttleSetpoint_mbar : REAL;  // pressure asked of the analog throttle controller
END_VAR
VAR CONSTANT
    PUMP_TAU_S        : REAL := 2;      // pumping speed: time constant in seconds
    VENT_TAU_S        : REAL := 2;      // venting speed
    BASE_mbar         : REAL := 0.05;   // best pressure the pump reaches with no gas
    MBAR_PER_SCCM     : REAL := 0.003;  // pressure added by gas flow with the throttle fully open
    ATMOSPHERE_mbar   : REAL := 1013;
    ATM_SWITCH_mbar   : REAL := 900;    // atmosphere switch makes above this
    EPD_END_LEVEL     : REAL := 20;     // endpoint signal after the material is etched away
    EPD_TAU_S         : REAL := 15;     // how fast the endpoint signal falls while etching
END_VAR

IF NOT GVL_Sim.enabled THEN
    firstScanDone := FALSE;
    RETURN;
END_IF

// ---------- scan time ----------
IF firstScanDone THEN
    dt_s := TIME_TO_REAL(TIME() - lastTime) / 1000.0;
ELSE
    dt_s := 0;
    firstScanDone := TRUE;
END_IF
lastTime := TIME();

// ---------- what the outputs ask for ----------
vacValveOpen := GVL.local_do01_byte1.1;
ventValveOpen := GVL.local_do01_byte1.2;
throttleOn := GVL.local_do01_byte1.4;
plasmaOn := GVL.local_do01_byte1.0;

// MFC flow follows its setpoint while both of its valves are on (in = even bit, out = odd bit)
flow_sccm[1] := SEL(GVL.local_do01_byte3.0 AND GVL.local_do01_byte3.1, 0,
    SimScale(DINT_TO_REAL(GVL.local_ao01_ch1), GVL.model.mfc01.setpoint.scaled_min, GVL.model.mfc01.setpoint.scaled_max,
             GVL.model.mfc01.setpoint.raw_min, GVL.model.mfc01.setpoint.raw_max) * GVL_Sim.mfcFlowScale_pct / 100);
flow_sccm[2] := SEL(GVL.local_do01_byte3.2 AND GVL.local_do01_byte3.3, 0,
    SimScale(DINT_TO_REAL(GVL.local_ao01_ch2), GVL.model.mfc02.setpoint.scaled_min, GVL.model.mfc02.setpoint.scaled_max,
             GVL.model.mfc02.setpoint.raw_min, GVL.model.mfc02.setpoint.raw_max) * GVL_Sim.mfcFlowScale_pct / 100);
flow_sccm[3] := SEL(GVL.local_do01_byte3.4 AND GVL.local_do01_byte3.5, 0,
    SimScale(DINT_TO_REAL(GVL.local_ao01_ch3), GVL.model.mfc03.setpoint.scaled_min, GVL.model.mfc03.setpoint.scaled_max,
             GVL.model.mfc03.setpoint.raw_min, GVL.model.mfc03.setpoint.raw_max) * GVL_Sim.mfcFlowScale_pct / 100);
flow_sccm[4] := SEL(GVL.local_do01_byte3.6 AND GVL.local_do01_byte3.7, 0,
    SimScale(DINT_TO_REAL(GVL.local_ao01_ch4), GVL.model.mfc04.setpoint.scaled_min, GVL.model.mfc04.setpoint.scaled_max,
             GVL.model.mfc04.setpoint.raw_min, GVL.model.mfc04.setpoint.raw_max) * GVL_Sim.mfcFlowScale_pct / 100);
totalFlow_sccm := flow_sccm[1] + flow_sccm[2] + flow_sccm[3] + flow_sccm[4];

throttleSetpoint_mbar := SimScale(DINT_TO_REAL(GVL.local_ao02_ch1),
    GVL.model.throttle_setpt.scaled_min, GVL.model.throttle_setpt.scaled_max,
    GVL.model.throttle_setpt.raw_min, GVL.model.throttle_setpt.raw_max);
power_W := SEL(plasmaOn, 0, SimScale(DINT_TO_REAL(GVL.local_ao02_ch2),
    GVL.model.ps_setpt.scaled_min, GVL.model.ps_setpt.scaled_max,
    GVL.model.ps_setpt.raw_min, GVL.model.ps_setpt.raw_max));

// ---------- chamber pressure ----------
IF ventValveOpen THEN
    // Venting: heads for atmosphere
    GVL_Sim.pressure_mbar := GVL_Sim.pressure_mbar + (ATMOSPHERE_mbar - GVL_Sim.pressure_mbar) * MIN(dt_s / VENT_TAU_S, 1);
ELSIF vacValveOpen THEN
    // Pumping: heads for base pressure plus what the gas adds, or the throttle setpoint while it controls
    IF throttleOn AND totalFlow_sccm > 0 THEN
        target_mbar := throttleSetpoint_mbar;
    ELSE
        target_mbar := BASE_mbar + totalFlow_sccm * MBAR_PER_SCCM;
    END_IF
    GVL_Sim.pressure_mbar := GVL_Sim.pressure_mbar + (target_mbar - GVL_Sim.pressure_mbar) * MIN(dt_s / PUMP_TAU_S, 1);
ELSE
    // Both valves closed: slow leak (and gas, if any, fills the chamber)
    GVL_Sim.pressure_mbar := GVL_Sim.pressure_mbar + (GVL_Sim.leakRate_mbarPerMin / 60 + totalFlow_sccm * 0.0001) * dt_s;
END_IF
GVL_Sim.pressure_mbar := LIMIT(BASE_mbar, GVL_Sim.pressure_mbar, ATMOSPHERE_mbar);

// ---------- endpoint signal: falls while etching, recovers when the plasma is off ----------
IF plasmaOn AND power_W > 0 THEN
    epd := epd + (EPD_END_LEVEL - epd) * MIN(dt_s / EPD_TAU_S, 1);
ELSE
    epd := 80;
END_IF

// ---------- analog inputs (counts from each input's own scaling) ----------
GVL.local_ai01_ch1 := SimCounts(flow_sccm[1], GVL.model.mfc01.feedback.raw_min, GVL.model.mfc01.feedback.raw_max,
                                GVL.model.mfc01.feedback.scaled_min, GVL.model.mfc01.feedback.scaled_max);
GVL.local_ai01_ch2 := SimCounts(flow_sccm[2], GVL.model.mfc02.feedback.raw_min, GVL.model.mfc02.feedback.raw_max,
                                GVL.model.mfc02.feedback.scaled_min, GVL.model.mfc02.feedback.scaled_max);
GVL.local_ai01_ch3 := SimCounts(flow_sccm[3], GVL.model.mfc03.feedback.raw_min, GVL.model.mfc03.feedback.raw_max,
                                GVL.model.mfc03.feedback.scaled_min, GVL.model.mfc03.feedback.scaled_max);
GVL.local_ai01_ch4 := SimCounts(flow_sccm[4], GVL.model.mfc04.feedback.raw_min, GVL.model.mfc04.feedback.raw_max,
                                GVL.model.mfc04.feedback.scaled_min, GVL.model.mfc04.feedback.scaled_max);
GVL.local_ai02_ch1 := SimCounts(SEL(throttleOn, 100, 50), GVL.model.throttle_pos.raw_min, GVL.model.throttle_pos.raw_max,
                                GVL.model.throttle_pos.scaled_min, GVL.model.throttle_pos.scaled_max);
GVL.local_ai02_ch2 := SimCounts(power_W, GVL.model.ps_feedback.raw_min, GVL.model.ps_feedback.raw_max,
                                GVL.model.ps_feedback.scaled_min, GVL.model.ps_feedback.scaled_max);
GVL.local_ai02_ch3 := SimCounts(GVL_Sim.pressure_mbar, GVL.model.press_gauge.raw_min, GVL.model.press_gauge.raw_max,
                                GVL.model.press_gauge.scaled_min, GVL.model.press_gauge.scaled_max);
GVL.local_ai02_ch4 := SimCounts(25, GVL.model.tc_temp.raw_min, GVL.model.tc_temp.raw_max,
                                GVL.model.tc_temp.scaled_min, GVL.model.tc_temp.scaled_max);
GVL.local_ai03_ch1 := SimCounts(epd, GVL.model.epd_signal.raw_min, GVL.model.epd_signal.raw_max,
                                GVL.model.epd_signal.scaled_min, GVL.model.epd_signal.scaled_max);

// ---------- door drive and digital inputs (wire = condition XOR polarity, like diC_fxn reads it) ----------
SimDoorDrive_PRG(scanTime_s := dt_s);
GVL.local_di01_byte1.0 := (GVL_Sim.doorPosition >= 150000) XOR GVL.model.door_switch.polarity;
GVL.local_di01_byte1.1 := (GVL_Sim.pressure_mbar > ATM_SWITCH_mbar) XOR GVL.model.atm_switch.polarity;
GVL.local_di01_byte1.2 := (GVL_Sim.doorPosition <= 0) XOR GVL.model.door_open_switch.polarity;
GVL.local_di01_byte1.3 := GVL_Sim.doorDriveError XOR GVL.model.door_drive_error.polarity;
GVL.local_di01_byte1.4 := GVL_Sim.microwaveAlarm XOR GVL.model.microwave_alarm.polarity;
GVL.local_di01_byte1.5 := GVL_Sim.safetyRelayOk XOR GVL.model.safety_relay_ok.polarity;
END_PROGRAM
