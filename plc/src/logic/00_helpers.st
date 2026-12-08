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
