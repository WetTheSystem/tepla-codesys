// Contract v2 enums. The numbers are shared with the HMI: never renumber, only add new values at the end.

{attribute 'qualified_only'}
{attribute 'strict'}
TYPE E_UnitState :
(
    UNDEFINED  := 0,   // PLC just started, state not set yet
    CLEARING   := 1,   // clearing alarms after an abort
    STOPPED    := 2,   // stopped; press Reset to get ready
    STARTING   := 3,   // checking everything before a run
    IDLE       := 4,   // ready; press Start to run the selected recipe
    EXECUTE    := 6,   // running the recipe
    STOPPING   := 7,   // operator pressed Stop: shutting down cleanly
    ABORTING   := 8,   // fault or Abort: RF off, gas off, valves closed
    ABORTED    := 9,   // safe after an abort; fix the cause, then Reset
    HOLDING    := 10,  // pausing the run: RF and gas off
    HELD       := 11,  // paused; press Unhold to continue or Stop to end
    UNHOLDING  := 12,  // resuming the run
    RESETTING  := 15,  // getting ready to run again
    COMPLETING := 16,  // recipe finished: purging and venting
    COMPLETE   := 17   // run finished; press Reset for the next run
) INT;
END_TYPE

{attribute 'qualified_only'}
{attribute 'strict'}
TYPE E_UnitMode :
(
    NONE        := 0,  // no mode chosen
    AUTO        := 1,  // recipes run; manual controls locked out
    MANUAL      := 2,  // operator drives valves, gas and power by hand
    MAINTENANCE := 3   // manual plus system tests and door setup
) INT;
END_TYPE

{attribute 'qualified_only'}
{attribute 'strict'}
TYPE E_StepPhase :
(
    NONE       := 0,  // not running a recipe
    PUMPDOWN   := 1,  // pumping the chamber to base pressure
    GAS_STAB   := 2,  // gas flowing, waiting for flow and pressure to settle
    POWER_STAB := 3,  // microwave on, waiting for power to settle
    PROCESS    := 4,  // etching until the step's end condition
    OVERETCH   := 5,  // extra etch time after endpoint
    PURGE      := 6,  // gas off, pumping out the chamber
    VENT       := 7   // bringing the chamber up to atmosphere
) INT;
END_TYPE

{attribute 'qualified_only'}
{attribute 'strict'}
TYPE E_ChamberState :
(
    UNKNOWN    := 0,  // not confirmed yet (startup)
    ATMOSPHERE := 1,  // at atmosphere, door may open
    PUMPING    := 2,  // pumping down
    AT_BASE    := 3,  // at base pressure, ready for gas
    PROCESS    := 4,  // gas and/or plasma in the chamber
    VENTING    := 5,  // venting up to atmosphere
    LEAK_CHECK := 6   // isolated for a leak-up test
) INT;
END_TYPE

{attribute 'qualified_only'}
{attribute 'strict'}
TYPE E_EmState :
(
    IDLE     := 0,  // waiting for a command
    RUNNING  := 1,  // working on the last command
    DONE     := 2,  // finished the last command
    STOPPING := 3,  // stopping cleanly
    ABORTING := 4,  // stopping fast and safe
    FAULTED  := 5   // failed; see statusText, then reset
) INT;
END_TYPE

{attribute 'qualified_only'}
{attribute 'strict'}
TYPE E_EndMode :
(
    TIME_ONLY := 0,  // step ends after its process time
    EPD_SLOPE := 1,  // ends when the endpoint signal stops changing
    EPD_ABS   := 2,  // ends when the endpoint signal reaches a level
    EPD_REL   := 3   // ends when the signal changes by a % from its start
) INT;
END_TYPE

{attribute 'qualified_only'}
{attribute 'strict'}
TYPE E_PressureCtlType :
(
    ASCII_T2BA := 0,  // MKS T2BA controller over the RS-232 cable
    ANALOG     := 1   // throttle valve on analog setpoint/position
) INT;
END_TYPE

{attribute 'qualified_only'}
{attribute 'strict'}
TYPE E_AlarmSeverity :
(
    NONE          := 0,  // no alarm
    WARNING       := 1,  // shown only, machine keeps running
    START_INHIBIT := 2,  // blocks Start, does not stop a run
    HOLD          := 3,  // pauses the run (RF and gas off)
    ABORT         := 4   // aborts the run to a safe state
) INT;
END_TYPE

{attribute 'qualified_only'}
{attribute 'strict'}
TYPE E_RecipeCmd :
(
    NONE     := 0,  // nothing to do
    LOAD     := 1,  // copy recipe [index] into the edit screen
    SAVE     := 2,  // check the edit screen and store it as recipe [index]
    VALIDATE := 3,  // check the edit screen without saving
    CLEAR    := 4,  // blank the edit screen
    SELECT   := 5   // make recipe [index] the one Start will run
) INT;
END_TYPE

{attribute 'qualified_only'}
{attribute 'strict'}
TYPE E_CmdResult :
(
    NONE        := 0,  // no command yet
    BUSY        := 1,  // working on it
    OK          := 2,  // done
    ERR_INDEX   := 3,  // recipe number out of range
    ERR_INVALID := 4,  // a value is out of its allowed range
    ERR_LOCKED  := 5,  // not allowed while a recipe is running
    ERR_MODE    := 6   // not allowed in the current mode
) INT;
END_TYPE

{attribute 'qualified_only'}
{attribute 'strict'}
TYPE E_SystemTest :
(
    NONE      := 0,  // no test selected
    LEAK_UP   := 1,  // isolate the chamber and measure pressure rise
    MFC_FLOW  := 2,  // flow one MFC and check its reading
    MFC_PRESS := 3   // flow one MFC and check chamber pressure
) INT;
END_TYPE
