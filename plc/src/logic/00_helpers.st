// Small helper functions used everywhere.

// Turns a time in seconds (how the HMI shows it) into a CODESYS TIME for timers.
// Rockwell note: CODESYS timers take a TIME value (T#5S), not a preset in milliseconds.
FUNCTION SecondsToTime : TIME
VAR_INPUT
    seconds : REAL;  // time in seconds, negative counts as 0
END_VAR
IF seconds <= 0 THEN
    SecondsToTime := T#0S;
ELSE
    SecondsToTime := REAL_TO_TIME(seconds * 1000.0);  // REAL_TO_TIME counts in milliseconds
END_IF
END_FUNCTION

// Turns a CODESYS TIME (from a timer's ET) into seconds for the HMI.
FUNCTION TimeToSeconds : REAL
VAR_INPUT
    value : TIME;  // a timer's elapsed time
END_VAR
TimeToSeconds := TIME_TO_REAL(value) / 1000.0;  // TIME_TO_REAL gives milliseconds
END_FUNCTION

// TRUE when a measured value is within +/- tolerance_pct of its setpoint.
// Example: setpoint 100, tolerance 5 % -> TRUE for 95 to 105.
FUNCTION IsWithinTolerance : BOOL
VAR_INPUT
    setpoint      : REAL;  // the value asked for
    measured      : REAL;  // the value read back
    tolerance_pct : REAL;  // allowed difference, % of setpoint
END_VAR
VAR
    band : REAL;  // allowed difference in engineering units
END_VAR
band := ABS(setpoint) * tolerance_pct / 100.0;
IsWithinTolerance := ABS(measured - setpoint) <= band;
END_FUNCTION
