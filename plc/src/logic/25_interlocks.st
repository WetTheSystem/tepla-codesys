// Every interlock bit on every output, in one place. Replaces monMFC_PRG.
// How it works (Thomas's doC pattern): an output turns on only when ALL bits in its
// permissive_mask are TRUE in permissives. Bit .0 is the request from the sequence or the
// manual screen; bits .1 and up are interlocks set here. DeviceSetup_PRG sets each mask.
// To see why an output is off in live view: compare permissives with permissive_mask.
PROGRAM Interlocks_PRG
VAR
    chamberUnderVacuum : BOOL;  // atmosphere switch off and pressure below the interlock pressure
    anyGasOn           : BOOL;  // at least one gas valve is open
END_VAR

chamberUnderVacuum := NOT GVL.model.atm_switch.ACTIVE
                  AND GVL.model.press_gauge.VALUE < GVL_Persist.settings.interlockPressure_mbar;
anyGasOn := GVL.model.mfc01.enabled.ACTIVE OR GVL.model.mfc02.enabled.ACTIVE
         OR GVL.model.mfc03.enabled.ACTIVE OR GVL.model.mfc04.enabled.ACTIVE;

// --- roughing (vacuum) valve: mask 2#11 ---
GVL.model.vac_valve.permissives.1 := NOT GVL.model.vent_valve.ACTIVE;      // never pump while venting

// --- vent valve: mask 2#111 ---
GVL.model.vent_valve.permissives.1 := NOT GVL.model.vac_valve.ACTIVE;      // never vent into the pump
GVL.model.vent_valve.permissives.2 := NOT anyGasOn;                         // gas off before venting

// --- microwave generator: mask 2#11_1111 ---
GVL.model.ps_enable.permissives.1 := GVL.model.safety_relay_ok.ACTIVE;     // safety relay healthy
GVL.model.ps_enable.permissives.2 := GVL.model.door_switch.ACTIVE;         // door closed
GVL.model.ps_enable.permissives.3 := chamberUnderVacuum;                    // chamber under vacuum
GVL.model.ps_enable.permissives.4 := anyGasOn;                              // plasma needs gas flowing
GVL.model.ps_enable.permissives.5 := NOT GVL_Alarms.summary.abortActive;   // no ABORT alarm on the list

// --- gas valves, MFC 1-4: mask 2#1111 (was monMFC_PRG, which skipped MFC 3) ---
GVL.model.mfc01.enabled.permissives.1 := chamberUnderVacuum;               // chamber under vacuum
GVL.model.mfc01.enabled.permissives.2 := NOT GVL.model.atm_switch.ACTIVE;  // atmosphere switch off
GVL.model.mfc01.enabled.permissives.3 := NOT GVL.model.vent_valve.ACTIVE;  // not venting

GVL.model.mfc02.enabled.permissives.1 := chamberUnderVacuum;
GVL.model.mfc02.enabled.permissives.2 := NOT GVL.model.atm_switch.ACTIVE;
GVL.model.mfc02.enabled.permissives.3 := NOT GVL.model.vent_valve.ACTIVE;

GVL.model.mfc03.enabled.permissives.1 := chamberUnderVacuum;
GVL.model.mfc03.enabled.permissives.2 := NOT GVL.model.atm_switch.ACTIVE;
GVL.model.mfc03.enabled.permissives.3 := NOT GVL.model.vent_valve.ACTIVE;

GVL.model.mfc04.enabled.permissives.1 := chamberUnderVacuum;
GVL.model.mfc04.enabled.permissives.2 := NOT GVL.model.atm_switch.ACTIVE;
GVL.model.mfc04.enabled.permissives.3 := NOT GVL.model.vent_valve.ACTIVE;

// --- light tower, horn, throttle enable: request bit .0 only, mask 2#1 ---
END_PROGRAM
