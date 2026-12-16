// Door: AMCI SD4840E2 stepper drive over Modbus TCP, and the door open/close sequence.
//
// Modbus TCP setup (device tree, not in this file): CPU > Ethernet > Modbus TCP Client >
// Modbus TCP Server (the drive's IP, port 502), one channel:
//   Read/Write Multiple Registers (FC23), every 20 ms,
//   read  10 registers from address 0     -> map to GVL_Door.fromDrive[0..9]
//   write 10 registers to   address 1024  <- map to GVL_Door.toDrive[0..9]
// Word numbers below are the AMCI manual's: toDrive[0] = command word 0, fromDrive[0] = status word 0.
// 32-bit values use the drive's default "multi-word" format: first word = value / 1000,
// second word = value MOD 1000 (so 140000 pulses = 140 | 0).

{attribute 'qualified_only'}
{attribute 'strict'}
TYPE E_DoorCommand :
(
    NONE        := 0,  // nothing asked
    OPEN        := 1,  // open the door (only at atmosphere with the roughing valve closed)
    CLOSE       := 2,  // close the door: fast move, then slow until the closed switch
    STOP        := 3,  // stop the door now
    RESET_FAULT := 4   // clear a drive fault and try again
) INT;
END_TYPE

{attribute 'qualified_only'}
{attribute 'strict'}
TYPE E_DriveStep :
(
    CONFIGURE         := 0,   // drive just powered up: send the configuration
    WAIT_FOR_CONFIG   := 1,   // wait for the drive to accept the configuration
    ENTER_COMMAND_MODE := 2,  // switch the drive to command mode
    READY             := 10,  // command mode, driver enabled, waiting for a move
    MOVING            := 11,  // a jog or move command is running
    STOPPING          := 12,  // stop sent, waiting for the motor to stop
    RESETTING         := 13,  // reset errors sent
    NO_COMMUNICATION  := 90   // no heartbeat from the drive
) INT;
END_TYPE

{attribute 'qualified_only'}
{attribute 'strict'}
TYPE E_DoorStep :
(
    IDLE                    := 0,   // waiting for a command, door not moving
    CHECK_SAFE_TO_OPEN      := 10,  // open: chamber at atmosphere and roughing valve closed?
    JOG_OPEN                := 11,  // open: jogging open until the door open switch
    FAST_CLOSE              := 20,  // close: fast move of doorInitialClosePulses toward closed
    SLOW_CLOSE              := 21,  // close: slow jog until the door closed switch
    STOP_DOOR               := 30,  // stop sent (operator Stop, a switch made, or a fault)
    FAULTED                 := 90   // timed out or drive fault; see alarms
) INT;
END_TYPE

{attribute 'qualified_only'}
VAR_GLOBAL
    fromDrive  : ARRAY[0..9] OF WORD;  // Modbus input registers 0-9 from the drive (status), mapped in the device tree
    toDrive    : ARRAY[0..9] OF WORD;  // Modbus holding registers 1024-1033 to the drive (commands), mapped in the device tree
    command    : E_DoorCommand;        // write a command; Door_PRG clears it
    step       : E_DoorStep;           // what the door sequence is doing
    statusText : STRING(80);           // what the door is doing, in words
    // Faults (alarms in Alarms_PRG). Cleared by the next command or by alarm Reset.
    openTimedOut   : BOOL;             // open switch not made within doorAlarmDelay_s
    closeTimedOut  : BOOL;             // closed switch not made within doorAlarmDelay_s
    notSafeToOpen  : BOOL;             // Open refused: chamber not at atmosphere or roughing valve open
    driveFaulted   : BOOL;             // the drive reports a fault, input error or command error
END_VAR
// object: GVL_Door

// Joins a multi-word value from the drive: thousands word and units word (both signed).
FUNCTION AmciJoin : DINT
VAR_INPUT
    thousands : WORD;  // first word: value / 1000
    units     : WORD;  // second word: value MOD 1000
END_VAR
AmciJoin := INT_TO_DINT(WORD_TO_INT(thousands)) * 1000 + INT_TO_DINT(WORD_TO_INT(units));
END_FUNCTION

// One AMCI SD4840E2 drive. Configures it at power-up, then runs jog, relative move, stop and reset.
// Rockwell analogy: this replaces the old AMCI AOIs (jog CW/CCW, relative move, reset errors).
FUNCTION_BLOCK AmciDrive_FB
VAR_INPUT
    jogCw          : BOOL;   // TRUE = jog clockwise (held)
    jogCcw         : BOOL;   // TRUE = jog counter-clockwise (held)
    moveRelative   : BOOL;   // rising edge: move by movePulses
    movePulses     : DINT;   // pulses to move, + = clockwise
    stop           : BOOL;   // TRUE = stop (decelerate)
    resetFault     : BOOL;   // rising edge: clear drive errors and faults
    speed          : DINT;   // pulses/s for the jog or move
    accel          : DINT;   // acceleration, steps/ms/s (1-5000)
    decel          : DINT;   // deceleration, steps/ms/s (1-5000)
END_VAR
VAR_OUTPUT
    step           : E_DriveStep;  // what the drive handling is doing
    ready          : BOOL;   // command mode, driver enabled, not moving, no error
    moving         : BOOL;   // motor is turning
    moveComplete   : BOOL;   // last relative move finished without error
    faulted        : BOOL;   // driver fault, input error, command error or configuration error
    commOk         : BOOL;   // drive heartbeat is toggling
    position       : DINT;   // motor position, pulses
END_VAR
VAR_IN_OUT
    fromDrive : ARRAY[0..9] OF WORD;  // status registers from the drive
    toDrive   : ARRAY[0..9] OF WORD;  // command registers to the drive
END_VAR
VAR
    status0    : WORD;         // status word 0 from the drive
    status1    : WORD;         // status word 1 from the drive
    moveEdge   : R_TRIG;       // rising edge of moveRelative
    resetEdge  : R_TRIG;       // rising edge of resetFault
    lastHeartbeat : BOOL;      // heartbeat bit on the previous scan
    heartbeatTimer : TON;      // runs while the heartbeat bit is not changing
    stepTimer  : TON;          // time in the current step
    lastStep   : E_DriveStep;  // step on the previous scan
END_VAR
VAR CONSTANT
    // Motor and drive settings: same values the old Rockwell program sent (Door_Driver:C).
    CONFIG_WORD_0    : WORD := 16#8005;  // configuration mode; IN1 = drive E-stop input, IN2/IN3 general purpose
    CONFIG_WORD_1    : WORD := 16#0006;  // multi-word number format; IN1 normally closed, IN2/IN3 normally open
    STARTING_SPEED   : WORD := 50;   // steps/s
    STEPS_PER_TURN   : WORD := 1000; // motor resolution
    IDLE_CURRENT_PCT : WORD := 20;   // % of motor current when stopped
    MOTOR_CURRENT_X10 : WORD := 25;  // motor current x 10 (25 = 2.5 A)
    LOOP_GAIN        : WORD := 5;    // current loop gain
    COMM_TIMEOUT     : TIME := T#2S; // heartbeat toggles every 0.5 s; 2 s still = drive lost
END_VAR

status0 := fromDrive[0];
status1 := fromDrive[1];
position := AmciJoin(fromDrive[2], fromDrive[3]);
moveEdge(CLK := moveRelative);
resetEdge(CLK := resetFault);

// Communication: status word 1 bit 11 toggles every 0.5 s in command mode
heartbeatTimer(IN := status1.11 = lastHeartbeat, PT := COMM_TIMEOUT);
lastHeartbeat := status1.11;
commOk := NOT heartbeatTimer.Q OR step < E_DriveStep.READY;  // no heartbeat before command mode

moving := status0.0 OR status0.1;              // moving CW or CCW
moveComplete := status0.7;
faulted := status1.7 OR status0.11 OR status0.12 OR status0.13;  // driver fault, input, command, config error

IF step <> lastStep THEN
    stepTimer(IN := FALSE);
    lastStep := step;
END_IF
stepTimer(IN := TRUE, PT := T#24H);

CASE step OF

E_DriveStep.CONFIGURE:
    // Write the configuration (word 0 bit 15 = configuration mode)
    toDrive[0] := CONFIG_WORD_0;
    toDrive[1] := CONFIG_WORD_1;
    toDrive[2] := 0;                   // starting speed, thousands
    toDrive[3] := STARTING_SPEED;      // starting speed, units
    toDrive[4] := STEPS_PER_TURN;
    toDrive[5] := 0;                   // reserved
    toDrive[6] := 0;                   // no encoder
    toDrive[7] := IDLE_CURRENT_PCT;
    toDrive[8] := MOTOR_CURRENT_X10;
    toDrive[9] := LOOP_GAIN;
    step := E_DriveStep.WAIT_FOR_CONFIG;

E_DriveStep.WAIT_FOR_CONFIG:
    // Accepted when status word 0 mirrors config word 0; 16#6408 means rejected
    IF fromDrive[0] = CONFIG_WORD_0 THEN
        step := E_DriveStep.ENTER_COMMAND_MODE;
    ELSIF stepTimer.ET > T#5S THEN
        step := E_DriveStep.CONFIGURE;    // try again (no answer, or rejected)
    END_IF

E_DriveStep.ENTER_COMMAND_MODE:
    // All command bits 0 (bit 15 = 0 is command mode), driver enabled
    toDrive[0] := 0;
    toDrive[1] := 16#8000;             // command word 1 bit 15: enable driver
    IF NOT status0.15 AND status0.14 THEN   // mode flag = command mode, module OK
        step := E_DriveStep.READY;
    ELSIF stepTimer.ET > T#5S THEN
        step := E_DriveStep.CONFIGURE;
    END_IF

E_DriveStep.READY:
    // Waiting for a command. The drive only starts a command on a 0 -> 1 change, so word 0 is 0 here
    toDrive[0] := 0;
    toDrive[1] := 16#8000;
    IF status0.13 THEN
        step := E_DriveStep.CONFIGURE;    // drive lost its configuration (power cycle)
    ELSIF resetEdge.Q THEN
        step := E_DriveStep.RESETTING;
    ELSIF NOT faulted AND (jogCw OR jogCcw OR moveEdge.Q) AND NOT stop THEN
        // Parameters: words 4-5 speed (multi-word), 6 accel, 7 decel, 8 current, 9 jerk
        toDrive[4] := DINT_TO_WORD(speed / 1000);
        toDrive[5] := DINT_TO_WORD(speed MOD 1000);
        toDrive[6] := DINT_TO_WORD(accel);
        toDrive[7] := DINT_TO_WORD(decel);
        toDrive[8] := MOTOR_CURRENT_X10;
        toDrive[9] := 0;                   // no jerk limit
        IF moveEdge.Q THEN
            toDrive[2] := DINT_TO_WORD(movePulses / 1000);
            toDrive[3] := DINT_TO_WORD(movePulses MOD 1000);
            toDrive[0] := 16#0002;         // relative move
        ELSIF jogCw THEN
            toDrive[2] := 0;               // a jog needs the target words at 0
            toDrive[3] := 0;
            toDrive[0] := 16#0080;         // jog CW (held)
        ELSE
            toDrive[2] := 0;
            toDrive[3] := 0;
            toDrive[0] := 16#0100;         // jog CCW (held)
        END_IF
        step := E_DriveStep.MOVING;
    END_IF
    ready := step = E_DriveStep.READY AND NOT faulted AND NOT moving;

E_DriveStep.MOVING:
    // Keep the command bit on; a jog stops when its input drops, a move when it completes
    IF stop OR faulted OR (toDrive[0] = 16#0080 AND NOT jogCw) OR (toDrive[0] = 16#0100 AND NOT jogCcw) THEN
        step := E_DriveStep.STOPPING;
    ELSIF toDrive[0] = 16#0002 AND moveComplete AND stepTimer.ET > T#200MS THEN
        toDrive[0] := 0;
        step := E_DriveStep.READY;
    END_IF

E_DriveStep.STOPPING:
    // Hold Move (decelerate), then back to ready once stopped
    toDrive[0] := 16#0004;
    toDrive[8] := MOTOR_CURRENT_X10;
    IF status0.3 AND stepTimer.ET > T#200MS THEN   // stopped
        toDrive[0] := 0;
        step := E_DriveStep.READY;
    ELSIF stepTimer.ET > T#5S THEN
        toDrive[0] := 16#0010;          // immediate stop if it did not stop by itself
    END_IF

E_DriveStep.RESETTING:
    // Reset Errors with driver disabled and Clear Driver Fault, then enable again
    toDrive[0] := 16#0400;
    toDrive[1] := 16#0400;             // clear driver fault, driver disabled
    toDrive[8] := MOTOR_CURRENT_X10;
    IF stepTimer.ET > T#500MS THEN
        toDrive[0] := 0;
        toDrive[1] := 16#8000;
        step := E_DriveStep.READY;
    END_IF

E_DriveStep.NO_COMMUNICATION:
    // Heartbeat lost: start again from configuration when it comes back
    toDrive[0] := 0;
    IF NOT heartbeatTimer.Q THEN
        step := E_DriveStep.CONFIGURE;
    END_IF
END_CASE

IF step >= E_DriveStep.READY AND step < E_DriveStep.NO_COMMUNICATION AND heartbeatTimer.Q THEN
    step := E_DriveStep.NO_COMMUNICATION;
END_IF
IF step <> E_DriveStep.READY THEN
    ready := FALSE;
END_IF
END_FUNCTION_BLOCK

// The door sequence. Open: jog open until the open switch. Close: fast move, then slow jog
// until the closed switch (same as the old machine's door close routine).
PROGRAM Door_PRG
VAR
    drive       : AmciDrive_FB;  // the AMCI drive
    stepTimer   : TON;           // time in the current step (door alarm delay)
    lastStep    : E_DoorStep;    // step on the previous scan
    newCommand  : E_DoorCommand; // command taken this scan
    jogOpen     : BOOL;          // ask the drive to jog the door open this scan
    jogClose    : BOOL;          // ask the drive to jog the door closed this scan
    moveClose   : BOOL;          // ask the drive for the fast close move
    stopDrive   : BOOL;          // ask the drive to stop
    resetDrive  : BOOL;          // ask the drive to clear its faults
    speed       : DINT;          // speed for this scan's motion, pulses/s
    accel       : DINT;          // acceleration for this scan's motion
    decel       : DINT;          // deceleration for this scan's motion
    safeToOpen  : BOOL;          // chamber at atmosphere and roughing valve closed
    recipeRunning : BOOL;        // unit is running a recipe: door buttons ignored
END_VAR
VAR CONSTANT
    OPEN_IS_CW : BOOL := FALSE;  // old program: open = CCW jog, close = CW (move +pulses, then CW jog)
END_VAR

safeToOpen := GVL.model.atm_switch.ACTIVE AND NOT GVL.model.vac_valve.ACTIVE;
recipeRunning := GVL_Unit.state = E_UnitState.EXECUTE OR GVL_Unit.state = E_UnitState.STARTING
              OR GVL_Unit.state = E_UnitState.HOLDING OR GVL_Unit.state = E_UnitState.HELD
              OR GVL_Unit.state = E_UnitState.UNHOLDING OR GVL_Unit.state = E_UnitState.STOPPING
              OR GVL_Unit.state = E_UnitState.COMPLETING;

// Abort stops the door wherever it is
IF GVL_Unit.state = E_UnitState.ABORTING AND GVL_Door.step <> E_DoorStep.IDLE
   AND GVL_Door.step <> E_DoorStep.STOP_DOOR AND GVL_Door.step <> E_DoorStep.FAULTED THEN
    GVL_Door.command := E_DoorCommand.STOP;
END_IF

// HMI buttons
IF NOT recipeRunning THEN
    IF GVL_Buttons.pressed.doorOpen THEN GVL_Door.command := E_DoorCommand.OPEN; END_IF
    IF GVL_Buttons.pressed.doorClose THEN GVL_Door.command := E_DoorCommand.CLOSE; END_IF
END_IF
IF GVL_HMI.Manual.doorStop THEN GVL_Door.command := E_DoorCommand.STOP; END_IF
IF GVL_HMI.Manual.doorResetFault THEN GVL_Door.command := E_DoorCommand.RESET_FAULT; END_IF
GVL_HMI.Manual.doorStop := FALSE;
GVL_HMI.Manual.doorResetFault := FALSE;

// ---------- take a command ----------
newCommand := GVL_Door.command;
GVL_Door.command := E_DoorCommand.NONE;
IF newCommand <> E_DoorCommand.NONE OR GVL_Buttons.pressed.alarmReset OR GVL_Buttons.pressed.reset THEN
    GVL_Door.openTimedOut := FALSE;
    GVL_Door.closeTimedOut := FALSE;
    GVL_Door.notSafeToOpen := FALSE;
END_IF
CASE newCommand OF
    E_DoorCommand.OPEN:        GVL_Door.step := E_DoorStep.CHECK_SAFE_TO_OPEN;
    E_DoorCommand.CLOSE:       GVL_Door.step := E_DoorStep.FAST_CLOSE;
    E_DoorCommand.STOP:        GVL_Door.step := E_DoorStep.STOP_DOOR;
    E_DoorCommand.RESET_FAULT: GVL_Door.step := E_DoorStep.STOP_DOOR;
END_CASE

// ---------- time in step ----------
IF GVL_Door.step <> lastStep THEN
    stepTimer(IN := FALSE);
    lastStep := GVL_Door.step;
END_IF
stepTimer(IN := TRUE, PT := T#24H);

jogOpen := FALSE;
jogClose := FALSE;
moveClose := FALSE;
stopDrive := FALSE;
resetDrive := newCommand = E_DoorCommand.RESET_FAULT;

// ---------- the steps ----------
CASE GVL_Door.step OF

E_DoorStep.IDLE:
    // Not moving. Maintenance: the jog buttons move the door by hand (still only open at atmosphere)
    GVL_Door.statusText := 'Door idle';
    // No jogging while aborting or aborted (press Reset first)
    IF GVL_Unit.mode = E_UnitMode.MAINTENANCE
       AND GVL_Unit.state <> E_UnitState.ABORTING AND GVL_Unit.state <> E_UnitState.ABORTED THEN
        jogOpen := GVL_HMI.Manual.doorJogOpen AND safeToOpen;
        jogClose := GVL_HMI.Manual.doorJogClose;
        speed := GVL_Persist.settings.doorOpenJogSpeed;
        accel := GVL_Persist.settings.doorOpenJogAccel;
        decel := GVL_Persist.settings.doorOpenJogDecel;
        IF jogClose THEN
            speed := GVL_Persist.settings.doorCloseJogSpeed;
            accel := GVL_Persist.settings.doorCloseJogAccel;
            decel := GVL_Persist.settings.doorCloseJogDecel;
        END_IF
    END_IF

E_DoorStep.CHECK_SAFE_TO_OPEN:
    // The door only opens with the chamber at atmosphere and the roughing valve closed
    GVL_Door.statusText := 'Door: checking it is safe to open';
    IF GVL.model.door_open_switch.ACTIVE THEN
        GVL_Door.step := E_DoorStep.IDLE;                // already open
    ELSIF safeToOpen THEN
        GVL_Door.step := E_DoorStep.JOG_OPEN;
    ELSE
        GVL_Door.notSafeToOpen := TRUE;
        GVL_Door.step := E_DoorStep.IDLE;
    END_IF

E_DoorStep.JOG_OPEN:
    // Jog open until the open switch makes
    GVL_Door.statusText := 'Door opening';
    jogOpen := safeToOpen;
    speed := GVL_Persist.settings.doorOpenJogSpeed;
    accel := GVL_Persist.settings.doorOpenJogAccel;
    decel := GVL_Persist.settings.doorOpenJogDecel;
    IF GVL.model.door_open_switch.ACTIVE OR NOT safeToOpen THEN
        GVL_Door.step := E_DoorStep.STOP_DOOR;
    ELSIF stepTimer.ET > SecondsToTime(GVL_Persist.settings.doorAlarmDelay_s) THEN
        GVL_Door.openTimedOut := TRUE;
        GVL_Door.step := E_DoorStep.FAULTED;
    END_IF

E_DoorStep.FAST_CLOSE:
    // Fast relative move of doorInitialClosePulses toward closed
    GVL_Door.statusText := 'Door closing (fast)';
    moveClose := TRUE;
    speed := GVL_Persist.settings.doorInitialCloseSpeed;
    accel := GVL_Persist.settings.doorInitialCloseAccel;
    decel := GVL_Persist.settings.doorInitialCloseDecel;
    IF GVL.model.door_switch.ACTIVE THEN
        GVL_Door.step := E_DoorStep.STOP_DOOR;               // closed early
    ELSIF drive.moveComplete AND stepTimer.ET > T#500MS THEN
        GVL_Door.step := E_DoorStep.SLOW_CLOSE;
    ELSIF stepTimer.ET > SecondsToTime(GVL_Persist.settings.doorAlarmDelay_s) THEN
        GVL_Door.closeTimedOut := TRUE;
        GVL_Door.step := E_DoorStep.FAULTED;
    END_IF

E_DoorStep.SLOW_CLOSE:
    // Slow jog until the closed switch makes
    GVL_Door.statusText := 'Door closing (slow)';
    jogClose := TRUE;
    speed := GVL_Persist.settings.doorCloseJogSpeed;
    accel := GVL_Persist.settings.doorCloseJogAccel;
    decel := GVL_Persist.settings.doorCloseJogDecel;
    IF GVL.model.door_switch.ACTIVE THEN
        GVL_Door.step := E_DoorStep.STOP_DOOR;
    ELSIF stepTimer.ET > SecondsToTime(GVL_Persist.settings.doorAlarmDelay_s) THEN
        GVL_Door.closeTimedOut := TRUE;
        GVL_Door.step := E_DoorStep.FAULTED;
    END_IF

E_DoorStep.STOP_DOOR:
    // Stop the motor, then idle
    GVL_Door.statusText := 'Door stopping';
    stopDrive := TRUE;
    IF NOT drive.moving AND stepTimer.ET > T#300MS THEN
        GVL_Door.step := E_DoorStep.IDLE;
    END_IF

E_DoorStep.FAULTED:
    // Timed out: motor stopped. Send Open, Close or Reset door fault to retry
    GVL_Door.statusText := 'Door fault: see alarms';
    stopDrive := TRUE;

ELSE
    GVL_Door.step := E_DoorStep.FAULTED;
END_CASE

// ---------- the drive ----------
// Direction: open = CW when OPEN_IS_CW; close is the other way (negative pulses when open is CW)
IF OPEN_IS_CW THEN
    drive(jogCw := jogOpen, jogCcw := jogClose, movePulses := -GVL_Persist.settings.doorInitialClosePulses,
          fromDrive := GVL_Door.fromDrive, toDrive := GVL_Door.toDrive,
          moveRelative := moveClose, stop := stopDrive, resetFault := resetDrive,
          speed := speed, accel := accel, decel := decel);
ELSE
    drive(jogCw := jogClose, jogCcw := jogOpen, movePulses := GVL_Persist.settings.doorInitialClosePulses,
          fromDrive := GVL_Door.fromDrive, toDrive := GVL_Door.toDrive,
          moveRelative := moveClose, stop := stopDrive, resetFault := resetDrive,
          speed := speed, accel := accel, decel := decel);
END_IF
GVL_Door.driveFaulted := drive.faulted AND drive.commOk;

// ---------- HMI ----------
GVL_HMI.Sts.doorText := GVL_Door.statusText;
GVL_HMI.Sts.doorMoving := drive.moving;
GVL_HMI.Sts.doorFault := GVL_Door.driveFaulted OR GVL.model.door_drive_error.ACTIVE;
GVL_HMI.Sts.doorCommOk := drive.commOk;
GVL_HMI.Sts.doorPosition := drive.position;
END_PROGRAM
