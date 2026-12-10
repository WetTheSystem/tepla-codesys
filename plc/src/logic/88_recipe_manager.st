// Recipe manager: the HMI Recipes screen. Load, save, check, clear and select recipes 1-20.
// The HMI writes GVL_HMI.Recipe.number and .command; RecipeManager_PRG does the job, sets .result
// and puts .command back to NONE. Saved recipes live in GVL_Persist.recipes (survive power-off).
// A running recipe is never affected: the unit runs its own locked copy (GVL_Unit.runningRecipe).

// Checks one recipe. TRUE = it can run. problem says what is wrong, in words, for live view.
FUNCTION RecipeIsValid : BOOL
VAR_INPUT
    recipe   : ST_Recipe;    // the recipe to check
    settings : ST_Settings;  // machine settings (MFC ranges, pressure range)
END_VAR
VAR_OUTPUT
    problem  : STRING(80);   // first problem found, '' when the recipe is good
END_VAR
VAR
    step       : INT;        // recipe step 1-10
    mfc        : INT;        // MFC 1-4
    stepOk     : BOOL;       // this step passed every check
    anyGas     : BOOL;       // this step flows at least one gas
    enabledSteps : INT;      // number of enabled steps
END_VAR
VAR CONSTANT
    MAX_POWER_W     : REAL := 1000;    // microwave generator maximum
    MAX_STEP_TIME_s : REAL := 86400;   // 24 h
END_VAR

problem := '';
enabledSteps := 0;
FOR step := 1 TO GVL_Const.MAX_STEPS DO
    IF recipe.steps[step].enabled AND problem = '' THEN
        enabledSteps := enabledSteps + 1;
        stepOk := TRUE;
        anyGas := FALSE;
        // Gas: each flow between 0 and the MFC's full scale
        FOR mfc := 1 TO 4 DO
            IF recipe.steps[step].mfcSp_sccm[mfc] < 0 OR recipe.steps[step].mfcSp_sccm[mfc] > settings.mfcFullScale_sccm[mfc] THEN
                problem := CONCAT(CONCAT('Step ', INT_TO_STRING(step)), CONCAT(': gas ', CONCAT(INT_TO_STRING(mfc), ' flow outside 0 to full scale')));
                stepOk := FALSE;
            END_IF
            IF recipe.steps[step].mfcSp_sccm[mfc] > 0 THEN
                anyGas := TRUE;
            END_IF
        END_FOR
        // Pressure: above 0 and within the controller's range
        IF stepOk AND (recipe.steps[step].pressureSp_mbar <= 0 OR recipe.steps[step].pressureSp_mbar > settings.pressureFullScale_mbar) THEN
            problem := CONCAT(CONCAT('Step ', INT_TO_STRING(step)), ': pressure must be above 0 and within the controller range');
            stepOk := FALSE;
        END_IF
        // Power: plasma needs gas, and power within the generator's range
        IF stepOk AND recipe.steps[step].powerEnabled THEN
            IF NOT anyGas THEN
                problem := CONCAT(CONCAT('Step ', INT_TO_STRING(step)), ': plasma needs at least one gas');
                stepOk := FALSE;
            ELSIF recipe.steps[step].powerSp_W <= 0 OR recipe.steps[step].powerSp_W > MAX_POWER_W THEN
                problem := CONCAT(CONCAT('Step ', INT_TO_STRING(step)), ': power must be 1-1000 W');
                stepOk := FALSE;
            END_IF
        END_IF
        // Times: the step needs a length; delays can not be negative
        IF stepOk AND (recipe.steps[step].processTime_s <= 0 OR recipe.steps[step].processTime_s > MAX_STEP_TIME_s) THEN
            problem := CONCAT(CONCAT('Step ', INT_TO_STRING(step)), ': process time must be above 0');
            stepOk := FALSE;
        END_IF
        IF stepOk AND (recipe.steps[step].pressureAlarmDelay_s < 1 OR recipe.steps[step].endpointDelay_s < 0
                       OR recipe.steps[step].overetch_s < 0) THEN
            problem := CONCAT(CONCAT('Step ', INT_TO_STRING(step)), ': a delay or overetch time is negative');
            stepOk := FALSE;
        END_IF
    END_IF
END_FOR
IF problem = '' AND enabledSteps = 0 THEN
    problem := 'No step is enabled';
END_IF
RecipeIsValid := problem = '';
END_FUNCTION

PROGRAM RecipeManager_PRG
VAR
    command    : E_RecipeCmd;  // command taken this scan
    number     : INT;          // recipe number the command acts on
    numberOk   : BOOL;         // number is 1-20
    unitBusy   : BOOL;         // a recipe is running (selecting another one is locked out)
    blank      : ST_Recipe;    // an empty recipe, used by CLEAR
    problem    : STRING(80);   // why the command failed, in words; shown on the HMI as Recipe.problem
    n          : INT;          // recipe number in the names loop
END_VAR

command := GVL_HMI.Recipe.command;
number := GVL_HMI.Recipe.number;
numberOk := number >= 1 AND number <= GVL_Const.MAX_RECIPES;
IF command <> E_RecipeCmd.NONE THEN
    problem := '';   // a new command clears the last reason
END_IF
unitBusy := NOT (GVL_Unit.state = E_UnitState.STOPPED OR GVL_Unit.state = E_UnitState.IDLE
              OR GVL_Unit.state = E_UnitState.ABORTED OR GVL_Unit.state = E_UnitState.COMPLETE);

CASE command OF

E_RecipeCmd.LOAD:
    // Copy saved recipe [number] to the edit screen
    IF numberOk THEN
        GVL_HMI.Recipe.edit := GVL_Persist.recipes[number];
        GVL_HMI.Recipe.result := E_CmdResult.OK;
    ELSE
        problem := 'Recipe number must be 1-20';
        GVL_HMI.Recipe.result := E_CmdResult.ERR_INDEX;
    END_IF

E_RecipeCmd.SAVE:
    // Check the edit screen, then store it as recipe [number]
    IF NOT numberOk THEN
        problem := 'Recipe number must be 1-20';
        GVL_HMI.Recipe.result := E_CmdResult.ERR_INDEX;
    ELSIF NOT RecipeIsValid(recipe := GVL_HMI.Recipe.edit, settings := GVL_Persist.settings, problem => problem) THEN
        GVL_HMI.Recipe.result := E_CmdResult.ERR_INVALID;
    ELSE
        GVL_Persist.recipes[number] := GVL_HMI.Recipe.edit;
        GVL_HMI.Recipe.result := E_CmdResult.OK;
    END_IF

E_RecipeCmd.VALIDATE:
    // Check the edit screen without saving
    IF RecipeIsValid(recipe := GVL_HMI.Recipe.edit, settings := GVL_Persist.settings, problem => problem) THEN
        GVL_HMI.Recipe.result := E_CmdResult.OK;
    ELSE
        GVL_HMI.Recipe.result := E_CmdResult.ERR_INVALID;
    END_IF

E_RecipeCmd.CLEAR:
    // Blank the edit screen (nothing saved until SAVE)
    GVL_HMI.Recipe.edit := blank;
    GVL_HMI.Recipe.result := E_CmdResult.OK;

E_RecipeCmd.SELECT:
    // Make recipe [number] the one Start runs; not while a recipe is running
    IF NOT numberOk THEN
        problem := 'Recipe number must be 1-20';
        GVL_HMI.Recipe.result := E_CmdResult.ERR_INDEX;
    ELSIF unitBusy THEN
        problem := 'Can not change the recipe while one is running';
        GVL_HMI.Recipe.result := E_CmdResult.ERR_LOCKED;
    ELSE
        GVL_Persist.selectedRecipe := number;
        GVL_HMI.Recipe.result := E_CmdResult.OK;
    END_IF

END_CASE
GVL_HMI.Recipe.command := E_RecipeCmd.NONE;
GVL_HMI.Recipe.problem := problem;

// Pick list and selection for the HMI
FOR n := 1 TO GVL_Const.MAX_RECIPES DO
    GVL_HMI.Recipe.names[n] := GVL_Persist.recipes[n].name;
END_FOR
GVL_HMI.Recipe.selected := GVL_Persist.selectedRecipe;
END_PROGRAM
