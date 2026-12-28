// GVL_HMI v4 as a JavaScript object. Same names, same nesting, same [0..n] arrays as
// plc/src/contract/*.st, so every binding in the prototype is the tag the EBPro object will use.
// Enum values are plain numbers, as they arrive on the Weintek panel (INT).

const E = {
  UnitState: { UNDEFINED: 0, CLEARING: 1, STOPPED: 2, STARTING: 3, IDLE: 4, EXECUTE: 6, STOPPING: 7,
               ABORTING: 8, ABORTED: 9, HOLDING: 10, HELD: 11, UNHOLDING: 12, RESETTING: 15,
               COMPLETING: 16, COMPLETE: 17 },
  UnitMode: { NONE: 0, AUTO: 1, MANUAL: 2, MAINTENANCE: 3 },
  StepPhase: { NONE: 0, PUMPDOWN: 1, GAS_STAB: 2, POWER_STAB: 3, PROCESS: 4, OVERETCH: 5, PURGE: 6, VENT: 7 },
  ChamberState: { UNKNOWN: 0, ATMOSPHERE: 1, PUMPING: 2, AT_BASE: 3, PROCESS: 4, VENTING: 5, LEAK_CHECK: 6 },
  EndMode: { TIME_ONLY: 0, EPD_SLOPE: 1, EPD_ABS: 2, EPD_REL: 3 },
  PressureCtlType: { ASCII_T2BA: 0, ANALOG: 1, NO_THROTTLE: 2 },   // v4: NO_THROTTLE = this machine
  AlarmSeverity: { NONE: 0, WARNING: 1, START_INHIBIT: 2, HOLD: 3, ABORT: 4 },
  RecipeCmd: { NONE: 0, LOAD: 1, SAVE: 2, VALIDATE: 3, CLEAR: 4, SELECT: 5 },
  CmdResult: { NONE: 0, BUSY: 1, OK: 2, ERR_INDEX: 3, ERR_INVALID: 4, ERR_LOCKED: 5, ERR_MODE: 6 },
  SystemTest: { NONE: 0, LEAK_UP: 1, MFC_FLOW: 2, MFC_PRESS: 3 },
};

const HMI_INTERFACE_VERSION = 4;
// Same as GVL_Const.MFC_FITTED: MFC 1 = N2, MFC 2 = O2, MFC 3 and 4 are spare slots ([0] unused).
// The screens hide gas lines that are not fitted. Set TRUE here and in the PLC when one is added.
const MFC_FITTED = [false, true, true, false, false];
const MFCS = [1, 2, 3, 4].filter(i => MFC_FITTED[i]);
const MAX_RECIPES = 20;
const MAX_STEPS = 10;

// Start blocker bits, from docs/logic.md "Start blockers"
const START_BLOCKERS = [
  'Switch to Auto mode',
  'Machine is not Idle: press Reset',
  'An alarm blocks Start: see the Alarms screen',
  'E-stop pressed or safety relay open',
  'Close the door',
  'Selected recipe is empty or not 1-20',
];

function newRecipeStep() {
  return { enabled: false, endMode: 0, mfcSp_sccm: [0, 0, 0, 0, 0], pressureSp_mbar: 0,
           pressureAlarmDelay_s: 20, powerEnabled: true, powerSp_W: 0, processTime_s: 0,
           endpointDelay_s: 0, endpointLevel: 0, endpointSlope_pctPer10s: 0, endpointChange_pct: 0,
           overetch_s: 0 };
}
function newRecipe() {
  const steps = [];
  for (let i = 0; i <= MAX_STEPS; i++) steps.push(newRecipeStep());
  return { name: '', comment: '', ventAfterRun: false, steps };   // ventAfterRun: v3, FALSE = stay under vacuum after the run
}
function newDevice() {
  return { pbAuto: false, pbManual: false, pbOn: false, pbOff: false,
           inManual: false, isOn: false, manualAllowed: false };
}

const GVL_HMI = {
  Cmd: { start: false, stop: false, abort: false, reset: false, hold: false, unhold: false,
         skipStep: false, pumpdown: false, vent: false, doorOpen: false, doorClose: false,
         alarmAck: false, alarmReset: false, applySettings: false, modeRequest: 1, heartbeat: 0,
         stopAndVent: false },   // stopAndVent: v3, Stop that vents at the end
  Sts: { interfaceVersion: 4, heartbeatEcho: 0, hmiCommOk: true, statusText: '', vacuumText: '',
         doorText: '', unitState: 0, unitMode: 1, stepPhase: 0, chamberState: 1, canStart: false,
         startBlockers: 0, lastResult: 0, recipeNumber: 0, recipeName: '', stepNumber: 0,
         stepCount: 0, stepElapsed_s: 0, stepRemaining_s: 0, runElapsed_s: 0,
         pressure_mbar: 1013, pressureSp_mbar: 0, throttlePos_pct: 100, pressureCtlOk: true,
         mfcFlow_sccm: [0, 0, 0, 0, 0], mfcSp_sccm: [0, 0, 0, 0, 0],
         mfcOn: [false, false, false, false, false], mfcFault: [false, false, false, false, false],
         powerSp_W: 0, forwardPower_W: 0, plasmaOn: false, chamberTemp_C: 22, endpointSignal: 0,
         endpointStart: 0, vacuumValveOpen: false, ventValveOpen: false, atAtmosphere: true,
         safetyOk: true, doorClosed: true, doorOpen: false, doorMoving: false, doorFault: false,
         doorCommOk: true, doorPosition: 142000, lightGreen: false, lightAmber: true,
         lightRed: false, horn: false },
  Set: { basePressure_mbar: 1.0, crossoverPressure_mbar: 100, interlockPressure_mbar: 900,
         maxPressureWithGas_mbar: 12.5, pumpdownTimeout_s: 100, ventTimeout_s: 90,
         overventTime_s: 5, purgeTime_s: 0, leakCheckTime_s: 60,   // v3: ventAfterRecipe moved into each recipe (ventAfterRun)
         leakAllowed_mbarPerMin: 0.1,
         gasName: ['', 'N2 500', 'O2 500', 'Spare 3', 'Spare 4'],
         mfcFullScale_sccm: [0, 500, 500, 500, 200], mfcAlarm_pct: [0, 5, 5, 5, 5],
         mfcAlarmDelay_s: [0, 6, 6, 6, 6], gasStabTime_s: 0, pressureStab_pct: 10,
         pressureStabTime_s: 8, pressureAlarm_pct: 20, pressureCtlType: 2, pressureFullScale_mbar: 10,
         powerStab_pct: 5, powerStabTime_s: 2, powerAlarm_pct: 10, powerAlarmDelay_s: 10,
         maxTemp_C: 100, doorAlarmDelay_s: 100, doorOpenJogSpeed: 9000, doorOpenJogAccel: 50,
         doorOpenJogDecel: 50, doorCloseJogSpeed: 2000, doorCloseJogAccel: 50,
         doorCloseJogDecel: 50, doorInitialClosePulses: 140000, doorInitialCloseSpeed: 9000,
         doorInitialCloseAccel: 50, doorInitialCloseDecel: 50 },
  Recipe: { command: 0, number: 1, result: 0, selected: 0, edit: newRecipe(),
            names: new Array(MAX_RECIPES + 1).fill(''), problem: '',
            editUnsaved: false },   // editUnsaved: v3, edit screen differs from the stored recipe
  Manual: { vacuumValve: newDevice(), ventValve: newDevice(), microwave: newDevice(),
            pressureControl: newDevice(), mfc1: newDevice(), mfc2: newDevice(), mfc3: newDevice(),
            mfc4: newDevice(), mfcSp_sccm: [0, 0, 0, 0, 0], powerSp_W: 0, pressureSp_mbar: 0,
            throttleOpen: false, throttleClose: false, throttleHalt: false, throttleHome: false,
            doorJogOpen: false, doorJogClose: false, doorStop: false, doorResetFault: false,
            ignoreTolerances: false },
  Alarm: { active: new Array(8).fill(0), unacked: new Array(8).fill(0), activeCount: 0, worstSeverity: 0 },
  Test: { test: 0, mfc: 1, setpoint: 100, start: false, abort: false, running: false, done: false,
          passed: false, measured: 0, limitLow: 0, limitHigh: 0 },
};

// Read or write a tag by its path, e.g. tag('Sts.mfcFlow_sccm[2]') or tag('Cmd.start', true)
function tag(path, value) {
  const parts = path.replace(/\[(\d+)\]/g, '.$1').split('.');
  let obj = GVL_HMI;
  for (let i = 0; i < parts.length - 1; i++) obj = obj[parts[i]];
  const last = parts[parts.length - 1];
  if (value !== undefined) obj[last] = value;
  return obj[last];
}
