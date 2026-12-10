// Pressure control: holds chamber pressure at a setpoint with the downstream throttle valve.
// Two kinds of controller are supported; Settings > pressureCtlType picks one:
//  - ASCII_T2BA: MKS T2BA over the PLC's RS-232 port, same commands as the old machine
//    (O open, C close, H halt, J home, S1<sp> setpoint, D1 run setpoint, R6 read position).
//  - ANALOG: throttle valve controller on an analog setpoint, position read back on an analog input.
// Chamber pressure itself always comes from the pressure gauge input (press_gauge), as before.

{attribute 'qualified_only'}
{attribute 'strict'}
TYPE E_PressureCommand :
(
    NONE    := 0,  // nothing asked
    CONTROL := 1,  // control pressure at GVL_Pressure.setpoint_mbar
    OPEN    := 2,  // open the throttle valve fully (pump at full speed)
    CLOSE   := 3,  // close the throttle valve
    HALT    := 4,  // stop the throttle valve where it is
    HOME    := 5   // home the throttle valve (takes up to a minute)
) INT;
END_TYPE

{attribute 'qualified_only'}
VAR_GLOBAL
    command       : E_PressureCommand;  // write a command; Pressure_PRG clears it
    setpoint_mbar : REAL;               // pressure to hold while controlling
    controlling   : BOOL;               // the controller is holding setpoint_mbar
    atSetpoint    : BOOL;               // pressure has stayed within pressureStab_pct for pressureStabTime_s
    position_pct  : REAL;               // throttle valve position, 100 = fully open
    controllerOk  : BOOL;               // the controller is talking (ASCII) or present (analog)
    statusText    : STRING(80);         // what pressure control is doing, in words
END_VAR
// object: GVL_Pressure

// RS-232 link to the MKS T2BA. Sends one command and, if asked, reads back one reply line.
// This is the ONLY place in the project that uses ADR() (memory addresses): the CODESYS serial
// library (CAA SerialCom, namespace COM) needs them. Nothing here needs changing on site except
// the constants at the top.
FUNCTION_BLOCK T2baSerial_FB
VAR_INPUT
    send        : BOOL;        // rising edge: send command (and read a reply if expectReply)
    command     : STRING(20);  // text to send, without CR LF (added here)
    expectReply : BOOL;        // TRUE = wait for a reply line after sending
END_VAR
VAR_OUTPUT
    busy    : BOOL;        // sending or waiting for the reply
    done    : BOOL;        // TRUE for one scan when the command (and reply) finished
    error   : BOOL;        // TRUE for one scan when it failed (no port, no reply in time)
    reply   : STRING(80);  // last reply line, CR LF removed
    portOpen : BOOL;       // the serial port is open
END_VAR
VAR
    step        : INT;          // 0 open port, 1 ready, 2 writing, 3 reading
    sendEdge    : R_TRIG;       // detects the rising edge of send
    openPort    : COM.Open;     // serial library: open the port
    writePort   : COM.Write;    // serial library: write bytes
    readPort    : COM.Read;     // serial library: read bytes
    settings    : ARRAY[1..5] OF COM.PARAMETER;  // port, baud, parity, stop bits, data bits
    txText      : STRING(24);   // command + CR LF
    rxChunk     : STRING(80);   // bytes from one read
    rxLine      : STRING(80);   // bytes collected until LF
    replyTimer  : TON;          // limits the wait for a reply
    retryTimer  : TON;          // waits before trying to open the port again
END_VAR
VAR CONSTANT
    // CHECK ON SITE: COM port number of the P2CDS-622 RS-232 port, and the T2BA's serial settings.
    COM_PORT      : UDINT := 1;      // NOT confirmed: P2CDS-622 port number is not in the device files
    BAUD_RATE     : UDINT := 9600;   // NOT confirmed: old ProSoft module settings were not in the .ACD
    REPLY_TIMEOUT : TIME := T#1S;    // a reply must arrive within this
END_VAR

done := FALSE;
error := FALSE;
sendEdge(CLK := send);

CASE step OF
0:  // Open the serial port (retries every 5 s until it opens)
    settings[1].udiParameterId := COM.CAA_Parameter_Constants.udiPort;
    settings[1].udiValue := COM_PORT;
    settings[2].udiParameterId := COM.CAA_Parameter_Constants.udiBaudrate;
    settings[2].udiValue := BAUD_RATE;
    settings[3].udiParameterId := COM.CAA_Parameter_Constants.udiParity;
    settings[3].udiValue := INT_TO_UDINT(COM.PARITY.NONE);
    settings[4].udiParameterId := COM.CAA_Parameter_Constants.udiStopBits;
    settings[4].udiValue := INT_TO_UDINT(COM.STOPBIT.ONESTOPBIT);
    settings[5].udiParameterId := COM.CAA_Parameter_Constants.udiByteSize;
    settings[5].udiValue := 8;
    retryTimer(IN := TRUE, PT := T#5S);
    openPort(xExecute := TRUE, usiListLength := 5, pParameterList := ADR(settings));
    IF openPort.xDone THEN
        openPort(xExecute := FALSE);
        retryTimer(IN := FALSE);
        portOpen := TRUE;
        step := 1;
    ELSIF openPort.xError AND retryTimer.Q THEN
        openPort(xExecute := FALSE);  // try again next scan
        retryTimer(IN := FALSE);
    END_IF

1:  // Ready: wait for a command
    busy := FALSE;
    IF sendEdge.Q THEN
        txText := CONCAT(command, '$R$N');
        busy := TRUE;
        step := 2;
    END_IF

2:  // Write the command
    writePort(xExecute := TRUE, hCom := openPort.hCom, pBuffer := ADR(txText), szSize := INT_TO_UDINT(LEN(txText)),
              udiTimeOut := 500000);
    IF writePort.xDone THEN
        writePort(xExecute := FALSE);
        rxLine := '';
        IF expectReply THEN
            step := 3;
        ELSE
            done := TRUE;
            step := 1;
        END_IF
    ELSIF writePort.xError THEN
        writePort(xExecute := FALSE);
        error := TRUE;
        portOpen := FALSE;
        step := 0;  // reopen the port
    END_IF

3:  // Read until a whole line (ending in LF) has arrived, or time out
    replyTimer(IN := TRUE, PT := REPLY_TIMEOUT);
    readPort(xExecute := TRUE, hCom := openPort.hCom, pBuffer := ADR(rxChunk), szBuffer := SIZEOF(rxChunk) - 1,
             udiTimeOut := 0);
    IF readPort.xDone OR readPort.xError THEN
        IF readPort.xDone AND readPort.szSize > 0 THEN
            rxChunk[readPort.szSize] := 0;  // end the text after the bytes received
            rxLine := CONCAT(rxLine, rxChunk);
        END_IF
        readPort(xExecute := FALSE);
    END_IF
    IF FIND(rxLine, '$N') > 0 THEN
        // Whole line: keep the text before CR / LF
        IF FIND(rxLine, '$R') > 0 THEN
            reply := LEFT(rxLine, FIND(rxLine, '$R') - 1);
        ELSE
            reply := LEFT(rxLine, FIND(rxLine, '$N') - 1);
        END_IF
        replyTimer(IN := FALSE);
        done := TRUE;
        step := 1;
    ELSIF replyTimer.Q THEN
        replyTimer(IN := FALSE);
        readPort(xExecute := FALSE);
        error := TRUE;
        step := 1;
    END_IF
END_CASE
END_FUNCTION_BLOCK

// Turns a T2BA reply such as 'V+24.91' or 'P 3.5' into a number (the letter in front is skipped).
FUNCTION T2baReplyValue : REAL
VAR_INPUT
    reply : STRING(80);  // reply line from the T2BA
END_VAR
T2baReplyValue := STRING_TO_REAL(RIGHT(reply, LEN(reply) - 1));
END_FUNCTION

// The pressure control module.
PROGRAM Pressure_PRG
VAR
    link          : T2baSerial_FB;      // RS-232 link (ASCII controller only)
    pollTimer     : TON;                // time between position reads
    stableTimer   : TON;                // runs while pressure is inside the stabilisation band
    commLostTimer : TON;                // runs while the T2BA is not answering
    newCommand    : E_PressureCommand;  // command taken this scan
    sendText      : STRING(20);         // next text to send to the T2BA
    sendNow       : BOOL;               // a command is queued for the T2BA
    sentSetpoint_pct : REAL := -1;      // last setpoint sent, % of full scale (-1 = none yet)
    setpoint_pct  : REAL;               // setpoint wanted, % of full scale
    lastWasPositionRead : BOOL;         // the command in progress is the position read
    useAscii      : BOOL;               // Settings say the T2BA is fitted
    stopControl   : BOOL;               // unit state says stop controlling (Hold, Stop, Abort)
END_VAR
VAR CONSTANT
    POLL_TIME     : TIME := T#500MS;    // read the valve position this often
    COMM_TIMEOUT  : TIME := T#5S;       // no good reply for this long = controller not talking
END_VAR

useAscii := GVL_Persist.settings.pressureCtlType = E_PressureCtlType.ASCII_T2BA;

// Stop controlling on Hold, Stop and Abort: open the valve so the chamber pumps out
stopControl := GVL_Unit.state = E_UnitState.ABORTING OR GVL_Unit.state = E_UnitState.HOLDING
            OR GVL_Unit.state = E_UnitState.STOPPING;
IF stopControl AND GVL_Pressure.controlling THEN
    GVL_Pressure.command := E_PressureCommand.OPEN;
END_IF

// Manual throttle buttons (Manual or Maintenance mode only)
IF GVL_Unit.mode <> E_UnitMode.AUTO THEN
    IF GVL_HMI.Manual.throttleOpen THEN GVL_Pressure.command := E_PressureCommand.OPEN; END_IF
    IF GVL_HMI.Manual.throttleClose THEN GVL_Pressure.command := E_PressureCommand.CLOSE; END_IF
    IF GVL_HMI.Manual.throttleHalt THEN GVL_Pressure.command := E_PressureCommand.HALT; END_IF
    IF GVL_HMI.Manual.throttleHome THEN GVL_Pressure.command := E_PressureCommand.HOME; END_IF
END_IF
GVL_HMI.Manual.throttleOpen := FALSE;
GVL_HMI.Manual.throttleClose := FALSE;
GVL_HMI.Manual.throttleHalt := FALSE;
GVL_HMI.Manual.throttleHome := FALSE;

// ---------- take a command ----------
newCommand := GVL_Pressure.command;
GVL_Pressure.command := E_PressureCommand.NONE;
CASE newCommand OF
    E_PressureCommand.CONTROL:
        GVL_Pressure.controlling := TRUE;
        sentSetpoint_pct := -1;           // send the setpoint again
    E_PressureCommand.OPEN:
        GVL_Pressure.controlling := FALSE;
        sendText := 'O';
        sendNow := TRUE;
    E_PressureCommand.CLOSE:
        GVL_Pressure.controlling := FALSE;
        sendText := 'C';
        sendNow := TRUE;
    E_PressureCommand.HALT:
        GVL_Pressure.controlling := FALSE;
        sendText := 'H';
        sendNow := TRUE;
    E_PressureCommand.HOME:
        GVL_Pressure.controlling := FALSE;
        sendText := 'J';
        sendNow := TRUE;
END_CASE

// Setpoint as % of the controller's full scale (MKS convention; CHECK on the real T2BA)
IF GVL_Persist.settings.pressureFullScale_mbar > 0 THEN
    setpoint_pct := GVL_Pressure.setpoint_mbar / GVL_Persist.settings.pressureFullScale_mbar * 100.0;
END_IF

IF useAscii THEN
    // ---------- MKS T2BA over RS-232 ----------
    // Queue the setpoint (S1) then "run setpoint 1" (D1) whenever the setpoint changes
    IF GVL_Pressure.controlling AND setpoint_pct <> sentSetpoint_pct AND NOT sendNow AND NOT link.busy THEN
        sendText := CONCAT('S1', REAL_TO_STRING(setpoint_pct));
        sendNow := TRUE;
    END_IF

    // Read the valve position (R6) every POLL_TIME when nothing else is queued
    pollTimer(IN := NOT pollTimer.Q, PT := POLL_TIME);
    IF pollTimer.Q AND NOT sendNow AND NOT link.busy THEN
        sendText := 'R6';
        sendNow := TRUE;
    END_IF

    IF sendNow AND NOT link.busy AND link.portOpen THEN
        lastWasPositionRead := sendText = 'R6';
        link(send := TRUE, command := sendText, expectReply := lastWasPositionRead);
        sendNow := FALSE;
    ELSE
        link(send := FALSE);
    END_IF

    IF link.done THEN
        IF lastWasPositionRead THEN
            GVL_Pressure.position_pct := T2baReplyValue(link.reply);
        ELSIF LEFT(sendText, 2) = 'S1' THEN
            sendText := 'D1';             // setpoint sent: now tell the T2BA to run it
            sendNow := TRUE;
        ELSIF sendText = 'D1' THEN
            sentSetpoint_pct := setpoint_pct;
        END_IF
    END_IF
    commLostTimer(IN := NOT (link.done AND lastWasPositionRead), PT := COMM_TIMEOUT);
    GVL_Pressure.controllerOk := link.portOpen AND NOT commLostTimer.Q;
ELSE
    // ---------- analog throttle valve controller ----------
    // Enable and setpoint while controlling; open/close/halt/home are not available on the analog interface
    GVL.model.throttle_enable.permissives.0 := GVL_Pressure.controlling;
    IF GVL_Pressure.controlling THEN
        GVL.model.throttle_setpt.VALUE := GVL_Pressure.setpoint_mbar;
    ELSE
        GVL.model.throttle_setpt.VALUE := 0;
    END_IF
    GVL_Pressure.position_pct := GVL.model.throttle_pos.VALUE;
    GVL_Pressure.controllerOk := GVL.model.throttle_enable.present;
    link(send := FALSE);
END_IF

// ---------- at setpoint: inside pressureStab_pct for pressureStabTime_s ----------
stableTimer(IN := GVL_Pressure.controlling
                  AND IsWithinTolerance(GVL_Pressure.setpoint_mbar, GVL.model.press_gauge.VALUE,
                                        GVL_Persist.settings.pressureStab_pct),
            PT := SecondsToTime(GVL_Persist.settings.pressureStabTime_s));
GVL_Pressure.atSetpoint := stableTimer.Q;

// ---------- status ----------
IF NOT GVL_Pressure.controllerOk THEN
    GVL_Pressure.statusText := 'Pressure controller not answering';
ELSIF GVL_Pressure.atSetpoint THEN
    GVL_Pressure.statusText := 'Pressure at setpoint';
ELSIF GVL_Pressure.controlling THEN
    GVL_Pressure.statusText := 'Pressure control: moving to setpoint';
ELSE
    GVL_Pressure.statusText := 'Pressure control off';
END_IF
GVL_HMI.Sts.pressureSp_mbar := GVL_Pressure.setpoint_mbar;
GVL_HMI.Sts.pressureCtlOk := GVL_Pressure.controllerOk;
END_PROGRAM
