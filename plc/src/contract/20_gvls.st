{attribute 'qualified_only'}
VAR_GLOBAL CONSTANT
    HMI_INTERFACE_VERSION : UINT := 3;   // bump when GVL_HMI changes; the HMI checks Sts.interfaceVersion (v3: stopAndVent, ventAfterRun, editUnsaved, held)
    MAX_RECIPES           : INT := 20;   // recipes stored in the PLC
    MAX_STEPS             : INT := 10;   // steps per recipe
    MAX_ALARMS            : INT := 128;  // alarm numbers 0-127
END_VAR
// object: GVL_Const

{attribute 'qualified_only'}
VAR_GLOBAL
    Cmd     : ST_HmiCmd;      // buttons and requests from the HMI
    Sts     : ST_HmiSts;      // everything the HMI displays
    Set     : ST_Settings;    // Settings screen values; Cmd.applySettings checks and saves them
    Recipe  : ST_HmiRecipe;   // recipe edit screen and pick list
    Manual  : ST_HmiManual;   // manual control screen
    Alarm   : ST_HmiAlarm;    // alarm bits for the HMI event log
    Test    : ST_HmiTest;     // system tests screen
END_VAR
// object: GVL_HMI
