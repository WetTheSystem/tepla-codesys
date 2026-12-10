// GVL_Persist must live under Application in CODESYS (a persistent list is not allowed in the POU pool),
// so it is exported on its own as plc/export/contract_v2_persist.xml.

{attribute 'qualified_only'}
VAR_GLOBAL PERSISTENT RETAIN
    settings       : ST_Settings;                   // saved machine settings (survive power-off and download)
    recipes        : ARRAY[1..20] OF ST_Recipe;     // saved recipes 1-20
    selectedRecipe : INT := 1;                      // recipe Start will run
END_VAR
// object: GVL_Persist
