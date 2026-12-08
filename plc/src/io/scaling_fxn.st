// Fixed version of Thomas's scaling_fxn. Same inputs and outputs, so aiC_fxn and aoC_fxn
// do not change. What changed:
//  - the old code ignored inRawMin and inScaledMin (it did span x in). A 4-20 mA or
//    1-5 V signal scaled wrong. Now: out = (in - rawMin) x span + scaledMin.
//  - on a bad range the old code set out := 0 and then overwrote it with the last good
//    value. Now a bad range gives 0 and stays 0.
//  - scaledMin may now be bigger than scaledMax (inverse scaling, the old TODO).
FUNCTION_BLOCK scaling_fxn
VAR_INPUT
    in          : REAL;  // value to scale (raw counts for an input, engineering units for an output)
    inRawMax    : REAL;  // top of the incoming range
    inRawMin    : REAL;  // bottom of the incoming range
    inScaledMax : REAL;  // what inRawMax turns into
    inScaledMin : REAL;  // what inRawMin turns into
    offset      : REAL;  // added after scaling (calibration zero shift)
    factor      : REAL;  // multiplied after scaling (correction factor); 0 = not used
    noiseLevel  : REAL;  // at or below this the input counts as the bottom of the range
END_VAR
VAR_OUTPUT
    out : REAL;  // scaled value
END_VAR
VAR
    inputUsed : REAL;  // the input after the noise floor check
    scaled    : REAL;  // the input mapped onto the scaled range
    rangeOk   : BOOL;  // TRUE when the raw range is usable
END_VAR

// The raw range must have a size, or we would divide by zero
rangeOk := inRawMax > inRawMin;

// Readings in the noise count as the bottom of the range
IF in <= noiseLevel THEN
    inputUsed := inRawMin;
ELSE
    inputUsed := in;
END_IF

IF rangeOk THEN
    // Straight line through (rawMin, scaledMin) and (rawMax, scaledMax)
    scaled := (inputUsed - inRawMin) * (inScaledMax - inScaledMin) / (inRawMax - inRawMin) + inScaledMin;

    // Optional correction factor
    IF factor > 0 THEN
        scaled := scaled * factor;
    END_IF

    out := scaled + offset;
ELSE
    // Bad range setup: output zero so nothing runs on a made-up value
    out := 0;
END_IF
END_FUNCTION_BLOCK
