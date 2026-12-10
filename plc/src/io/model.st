// Thomas's device model: one entry per real device on the machine.
// The first 18 members are unchanged from Tepla001. The ones marked NEW were added for the
// Tepla 300 signals the old Rockwell machine had (sheet 1 and 2 of the 4690 schematic).
// IO addresses for the NEW points are placeholders until the panel wiring is confirmed.

TYPE model :
STRUCT
    ps_enable         : doC;  // microwave generator enable output
    vac_valve         : doC;  // roughing pump valve
    vent_valve        : doC;  // vent valve (nitrogen to the chamber)
    door_goopen       : doC;  // old plain door output; the stepper door does not use it
    throttle_enable   : doC;  // throttle valve enable (analog pressure control)
    throttle_setpt    : aoC;  // throttle valve setpoint (analog pressure control)
    throttle_pos      : aiC;  // throttle valve position feedback
    door_switch       : diC;  // door closed switch (ACTIVE = door shut)
    atm_switch        : diC;  // atmosphere pressure switch (ACTIVE = chamber at atmosphere)
    mfc01             : mfC;  // gas 1 mass flow controller
    mfc02             : mfC;  // gas 2 mass flow controller
    mfc03             : mfC;  // gas 3 mass flow controller
    mfc04             : mfC;  // gas 4 mass flow controller
    ps_setpt          : aoC;  // microwave power setpoint
    ps_feedback       : aiC;  // microwave forward power reading
    press_gauge       : aiC;  // chamber pressure gauge
    tc_temp           : aiC;  // chamber temperature (thermocouple)
    epd_signal        : aiC;  // endpoint detector signal
    door_open_switch  : diC;  // NEW: door open switch (ACTIVE = door fully open)
    door_drive_error  : diC;  // NEW: door drive error output from the AMCI drive
    microwave_alarm   : diC;  // NEW: microwave generator alarm contact (ACTIVE = generator faulted)
    safety_relay_ok   : diC;  // NEW: safety relay healthy (E-stop released, interlocks made)
    light_green       : doC;  // NEW: light tower green (running)
    light_amber       : doC;  // NEW: light tower amber (idle, held, attention)
    light_red         : doC;  // NEW: light tower red (alarm)
    horn              : doC;  // NEW: alarm horn
END_STRUCT
END_TYPE
