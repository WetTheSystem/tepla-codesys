// Simulated PLC for the HTML prototype. It plays the part of the CODESYS program behind GVL_HMI,
// close enough to try every screen: unit states, pumpdown/vent, door, recipe steps with endpoint,
// alarms, recipe manager, manual control and system tests. Status texts match plc/src/logic/*.st.
// It is NOT the PLC logic: the real behaviour is in plc/src/logic. Keep this file simple.

const S = GVL_HMI.Sts, C = GVL_HMI.Cmd, SET = GVL_HMI.Set, R = GVL_HMI.Recipe, M = GVL_HMI.Manual,
      A = GVL_HMI.Alarm, T = GVL_HMI.Test;
const US = E.UnitState, PH = E.StepPhase, CH = E.ChamberState;
const ATM_MBAR = 1013;

const SIM = {
  speed: 1,              // 1 = real time, 10 = ten times faster
  faults: {              // switches on the simulator panel
    estop: false, microwave: false, pressureCtl: false, door: false, doorComm: false,
    mfc: [false, false, false, false, false], bigLeak: false, noEndpoint: false,
  },
  recipes: [],           // stored recipes 1-20 (index 0 unused), like the PLC's persistent array
  history: [],           // event log: {time, n, what: 'ON' | 'OFF' | 'ACK'}
  trend: [],             // samples for the Trends screen, one per second
};

// ---------- example recipes ----------
function exampleStep(over) { return Object.assign(newRecipeStep(), { enabled: true }, over); }
function makeExampleRecipes() {
  for (let i = 0; i <= MAX_RECIPES; i++) SIM.recipes.push(newRecipe());
  SIM.recipes[1] = { name: 'O2 descum', comment: 'Short clean before bonding', ventAfterRun: false, steps: SIM.recipes[1].steps };
  SIM.recipes[1].steps[1] = exampleStep({ mfcSp_sccm: [0, 0, 200, 0, 0], pressureSp_mbar: 0.8,
    powerSp_W: 300, processTime_s: 60 });
  SIM.recipes[2] = { name: 'Resist strip EPD', comment: 'Ends on endpoint slope, 30 s overetch', ventAfterRun: true, steps: SIM.recipes[2].steps };
  SIM.recipes[2].steps[1] = exampleStep({ mfcSp_sccm: [0, 250, 50, 0, 0], pressureSp_mbar: 1.2,
    powerSp_W: 800, endMode: E.EndMode.EPD_SLOPE, processTime_s: 300, endpointDelay_s: 15,
    endpointSlope_pctPer10s: 1, overetch_s: 30 });
  SIM.recipes[3] = { name: 'N2/O2 clean', comment: 'Two steps: N2/O2 mix then O2 clean', ventAfterRun: false, steps: SIM.recipes[3].steps };
  SIM.recipes[3].steps[1] = exampleStep({ mfcSp_sccm: [0, 100, 40, 0, 0], pressureSp_mbar: 0.6,
    powerSp_W: 500, processTime_s: 90 });
  SIM.recipes[3].steps[2] = exampleStep({ mfcSp_sccm: [0, 0, 300, 0, 0], pressureSp_mbar: 1.2,
    powerSp_W: 400, processTime_s: 45 });
  for (let i = 1; i <= MAX_RECIPES; i++) R.names[i] = SIM.recipes[i].name;
  R.selected = 1; S.recipeNumber = 1; S.recipeName = SIM.recipes[1].name;
  SIM.loaded = 0;   // recipe number now on the edit screen (for the unsaved-changes check)
}

// ---------- alarms ----------
const alarm = {};          // n -> {severity, latched, unacked, timer, timeOn}
function alarmSeverity(n) { const a = ALARM_LIST.find(x => x.n === n); return a ? E.AlarmSeverity[a.severity] : 0; }
function raiseAlarm(n) {
  const a = alarm[n] || (alarm[n] = { latched: false, unacked: false, timer: 0 });
  if (a.latched) return;
  a.latched = true; a.unacked = true; a.timeOn = new Date();
  SIM.history.unshift({ time: new Date(), n, what: 'ON' });
  const sev = alarmSeverity(n);
  if (sev === E.AlarmSeverity.ABORT && ![US.ABORTING, US.ABORTED, US.CLEARING].includes(S.unitState)) S.unitState = US.ABORTING;
  if (sev === E.AlarmSeverity.HOLD && [US.EXECUTE, US.UNHOLDING, US.STARTING].includes(S.unitState)) S.unitState = US.HOLDING;
}
// Condition alarms: trip when the condition is TRUE for longer than the delay
function watch(n, condition, delay_s, dt) {
  const a = alarm[n] || (alarm[n] = { latched: false, unacked: false, timer: 0 });
  a.condition = condition;
  a.timer = condition ? a.timer + dt : 0;
  if (condition && a.timer >= delay_s) raiseAlarm(n);
}
function resetAlarms() {
  for (const n in alarm) {
    const a = alarm[n];
    if (a.latched && !a.condition) { a.latched = false; a.unacked = false; SIM.history.unshift({ time: new Date(), n: +n, what: 'OFF' }); }
  }
}
function ackAlarms() {
  for (const n in alarm) if (alarm[n].unacked) { alarm[n].unacked = false; SIM.history.unshift({ time: new Date(), n: +n, what: 'ACK' }); }
}
function publishAlarms() {
  A.active.fill(0); A.unacked.fill(0); A.activeCount = 0; A.worstSeverity = 0;
  for (const n in alarm) {
    const a = alarm[n];
    if (!a.latched) continue;
    A.active[Math.floor(n / 16)] |= 1 << (n % 16);
    if (a.unacked) A.unacked[Math.floor(n / 16)] |= 1 << (n % 16);
    A.activeCount++;
    A.worstSeverity = Math.max(A.worstSeverity, alarmSeverity(+n));
  }
}
function anyAlarmAtLeast(sev) { return Object.keys(alarm).some(n => alarm[n].latched && alarmSeverity(+n) >= sev); }

// ---------- machine internals ----------
const vac = { request: 'NONE', timer: 0, overvent: 0 };      // vacuum sequence: 'PUMP', 'VENT' or 'NONE'
const door = { request: 'NONE', timer: 0 };                  // 'OPEN', 'CLOSE' or 'NONE'
const exec = { steps: [], index: 0, phaseTime: 0, stable: 0, processTime: 0, overetch: 0, running: null, done: false };
const unitTimer = { t: 0 };
const throttle = { mode: 'AUTO', homing: 0 };                // AUTO = controls pressure; OPEN / CLOSE / HALT / HOME
const out = {};                                              // outputs this scan (who drives them is decided below)
let processClock = 0;                                        // endpoint curve time
let leakStart = null;

function sequenceRunning() {
  return [US.STARTING, US.EXECUTE, US.HOLDING, US.HELD, US.UNHOLDING, US.STOPPING, US.COMPLETING].includes(S.unitState);
}
function enterState(st) { S.unitState = st; unitTimer.t = 0; unitTimer.started = Math.random(); }

// ---------- one PLC scan ----------
function plcScan(dtReal) {
  const dt = dtReal * SIM.speed;
  S.heartbeatEcho = C.heartbeat;
  S.interfaceVersion = HMI_INTERFACE_VERSION;

  // Buttons: read once, then clear (the PLC clears Set ON buttons)
  const pressed = {};
  for (const k of ['start', 'stop', 'abort', 'reset', 'hold', 'unhold', 'skipStep', 'pumpdown', 'vent',
                   'doorOpen', 'doorClose', 'alarmAck', 'alarmReset', 'applySettings', 'stopAndVent']) { pressed[k] = C[k]; C[k] = false; }

  if (pressed.alarmAck) ackAlarms();
  if (pressed.alarmReset || pressed.reset) resetAlarms();

  modeChange();
  unitStateMachine(pressed, dt);
  if (S.unitState === US.EXECUTE) recipeExec(pressed, dt);
  else if (!sequenceRunning()) S.stepPhase = PH.NONE;
  operatorChamberButtons(pressed);
  vacuumSequence(dt);
  doorSequence(dt);
  manualDevices();
  systemTests(dt);
  decideOutputs();
  physics(dt);
  alarmsScan(dt);
  publishAlarms();
  startConditions();
  settingsApply(pressed);
  recipeManager();
  lightsAndTexts();
}

// ---------- mode ----------
function modeChange() {
  if (C.modeRequest === S.unitMode) return;
  if ([US.STOPPED, US.IDLE, US.ABORTED, US.COMPLETE, US.UNDEFINED].includes(S.unitState)) {
    S.unitMode = C.modeRequest;
    S.lastResult = E.CmdResult.OK;
  } else {
    C.modeRequest = S.unitMode;            // refused while a recipe is running
    S.lastResult = E.CmdResult.ERR_MODE;
  }
}

// ---------- unit state machine (PackML-lite, as Unit_PRG) ----------
function unitStateMachine(p, dt) {
  unitTimer.t += dt;
  if (p.abort && ![US.ABORTING, US.ABORTED, US.CLEARING].includes(S.unitState)) enterState(US.ABORTING);
  switch (S.unitState) {
    case US.UNDEFINED:
      S.statusText = 'Starting up';
      if (unitTimer.t > 1) enterState(US.STOPPED);
      break;
    case US.STOPPED:
      S.statusText = 'Stopped. Press Reset to get ready.';
      if (p.reset) enterState(US.RESETTING);
      break;
    case US.RESETTING:
      S.statusText = 'Resetting: waiting for alarms to clear';
      if (unitTimer.t > 1) enterState(anyAlarmAtLeast(E.AlarmSeverity.HOLD) ? US.STOPPED : US.IDLE);
      break;
    case US.IDLE:
      S.statusText = S.canStart ? 'Idle. Ready to start.' : 'Idle. Start is blocked: see start conditions.';
      if (p.start && S.canStart) enterState(US.STARTING);   // Stop does nothing here: nothing is running
      break;
    case US.STARTING:
      S.statusText = 'Starting: loading recipe';
      if (unitTimer.t > 1) { startRecipe(); enterState(US.EXECUTE); }
      break;
    case US.EXECUTE:
      if (p.hold) enterState(US.HOLDING);
      if (p.stop || p.stopAndVent) { exec.ventAtEnd = p.stopAndVent; enterState(US.STOPPING); }
      if (exec.done) { exec.ventAtEnd = exec.running.ventAfterRun; enterState(US.COMPLETING); }
      break;
    case US.HOLDING:
      S.statusText = 'Holding: turning microwave and gas off';
      if (unitTimer.t > 1) enterState(US.HELD);
      break;
    case US.HELD:
      S.statusText = anyAlarmAtLeast(E.AlarmSeverity.HOLD) ? 'Held by an alarm. Fix it, press Reset, then Unhold.'
                                                            : 'Held. Press Unhold to continue or Stop to end.';
      if (p.unhold && !anyAlarmAtLeast(E.AlarmSeverity.HOLD)) enterState(US.UNHOLDING);
      if (p.stop || p.stopAndVent) { exec.ventAtEnd = p.stopAndVent; enterState(US.STOPPING); }
      break;
    case US.UNHOLDING:
      S.statusText = 'Resuming: restoring gas and power';
      if (unitTimer.t > 1) { S.stepPhase = PH.GAS_STAB; exec.phaseTime = 0; exec.stable = 0; enterState(US.EXECUTE); }
      break;
    case US.STOPPING:
    case US.COMPLETING:
      // shutdown() writes the status text: purging, then venting
      if (shutdown(dt)) enterState(S.unitState === US.STOPPING ? US.STOPPED : US.COMPLETE);
      break;
    case US.COMPLETE:
      S.statusText = 'Run complete. Press Reset for the next run.';
      if (p.reset) enterState(US.RESETTING);
      break;
    case US.ABORTING:
      S.statusText = 'Aborting: microwave off, gas off, valves closing';
      vac.request = 'NONE';
      if (unitTimer.t > 1) enterState(US.ABORTED);
      break;
    case US.ABORTED:
      S.statusText = 'Aborted. Press Reset to go to Stopped.';
      if (p.reset) enterState(US.CLEARING);
      break;
    case US.CLEARING:
      S.statusText = 'Clearing: waiting for abort alarms to clear';
      if (unitTimer.t > 1) enterState(anyAlarmAtLeast(E.AlarmSeverity.ABORT) ? US.ABORTED : US.STOPPED);
      break;
  }
}

// ---------- recipe executor (as RecipeExec_PRG) ----------
function startRecipe() {
  exec.running = JSON.parse(JSON.stringify(SIM.recipes[R.selected]));   // copy locked at Start
  exec.steps = [];
  for (let i = 1; i <= MAX_STEPS; i++) if (exec.running.steps[i].enabled) exec.steps.push(i);
  exec.index = 0; exec.done = false; exec.processTime = 0;
  S.stepCount = exec.steps.length; S.runElapsed_s = 0;
  S.recipeNumber = R.selected; S.recipeName = exec.running.name;
  S.stepPhase = S.chamberState === CH.AT_BASE ? PH.GAS_STAB : PH.PUMPDOWN;
  exec.phaseTime = 0; exec.stable = 0;
}
function currentStep() { return exec.running.steps[exec.steps[exec.index]]; }
function nextPhase(ph) { S.stepPhase = ph; exec.phaseTime = 0; exec.stable = 0; }
function nextStep() {
  exec.index++; exec.processTime = 0;
  if (exec.index >= exec.steps.length) { exec.done = true; nextPhase(PH.PURGE); }
  else nextPhase(PH.GAS_STAB);
}
function recipeExec(p, dt) {
  exec.phaseTime += dt; S.runElapsed_s += dt;
  const st = currentStep();
  S.stepNumber = exec.steps[exec.index] || 0;
  if (p.skipStep && S.stepPhase >= PH.GAS_STAB && S.stepPhase <= PH.OVERETCH) { nextStep(); return; }
  switch (S.stepPhase) {
    case PH.PUMPDOWN:
      S.statusText = 'Pumping down to base pressure';
      vac.request = 'PUMP';
      if (S.chamberState === CH.AT_BASE) nextPhase(PH.GAS_STAB);
      break;
    case PH.GAS_STAB: {
      S.statusText = 'Gas on: waiting for flow and pressure to settle';
      const flowsOk = [1, 2, 3, 4].every(i => st.mfcSp_sccm[i] <= 0 || Math.abs(S.mfcFlow_sccm[i] - st.mfcSp_sccm[i]) <= st.mfcSp_sccm[i] * SET.mfcAlarm_pct[i] / 100);
      const pressOk = Math.abs(S.pressure_mbar - st.pressureSp_mbar) <= st.pressureSp_mbar * SET.pressureStab_pct / 100;
      exec.stable = flowsOk && pressOk ? exec.stable + dt : 0;
      if (exec.stable >= SET.pressureStabTime_s + SET.gasStabTime_s) nextPhase(st.powerEnabled ? PH.POWER_STAB : PH.PROCESS);
      else if (exec.phaseTime > st.pressureAlarmDelay_s) raiseAlarm(47);
      break;
    }
    case PH.POWER_STAB:
      S.statusText = 'Microwave on: waiting for power to settle';
      exec.stable = Math.abs(S.forwardPower_W - st.powerSp_W) <= st.powerSp_W * SET.powerStab_pct / 100 ? exec.stable + dt : 0;
      if (exec.stable >= SET.powerStabTime_s) { nextPhase(PH.PROCESS); processClock = 0; S.endpointStart = S.endpointSignal; exec.slopeRef = S.endpointSignal; exec.slopeT = 0; }
      else if (exec.phaseTime > 10) raiseAlarm(61);
      break;
    case PH.PROCESS: {
      exec.processTime += dt;
      // v4 alarm 48: pressure is only watched, not controlled. Alarm if it stays outside the band too long.
      const pressBand = st.pressureSp_mbar * SET.pressureAlarm_pct / 100;
      exec.pressOut = Math.abs(S.pressure_mbar - st.pressureSp_mbar) > pressBand ? (exec.pressOut || 0) + dt : 0;
      if (exec.pressOut > st.pressureAlarmDelay_s) raiseAlarm(48);
      const timeMode = st.endMode === E.EndMode.TIME_ONLY;
      S.statusText = timeMode ? 'Etching (timed)' : 'Etching: watching for endpoint';
      if (exec.processTime >= st.processTime_s) {
        if (!timeMode) raiseAlarm(100);           // endpoint not seen; ended on longest time
        nextStep(); break;
      }
      if (!timeMode && exec.processTime > st.endpointDelay_s && endpointReached(st, dt)) { nextPhase(PH.OVERETCH); exec.overetch = 0; }
      break;
    }
    case PH.OVERETCH:
      S.statusText = 'Overetch';
      exec.overetch += dt;
      if (exec.overetch >= st.overetch_s) nextStep();
      break;
  }
  S.stepElapsed_s = S.stepPhase === PH.PROCESS ? exec.processTime : exec.phaseTime;
  S.stepRemaining_s = st && S.stepPhase === PH.PROCESS ? Math.max(0, st.processTime_s - exec.processTime)
                    : st && S.stepPhase === PH.OVERETCH ? Math.max(0, st.overetch_s - exec.overetch) : 0;
}
function endpointReached(st, dt) {
  const sig = S.endpointSignal;
  if (st.endMode === E.EndMode.EPD_ABS) return sig <= st.endpointLevel;
  if (st.endMode === E.EndMode.EPD_REL) return S.endpointStart > 0 && (S.endpointStart - sig) / S.endpointStart * 100 >= st.endpointChange_pct;
  // EPD_SLOPE: compare with the reading 10 s ago
  exec.slopeT += dt;
  if (exec.slopeT < 10) return false;
  const change = Math.abs(sig - exec.slopeRef) / Math.max(exec.slopeRef, 0.001) * 100;
  exec.slopeRef = sig; exec.slopeT = 0;
  return change < st.endpointSlope_pctPer10s;
}
// After a run or Stop: purge, pump back to base pressure (always), then vent only if asked
// (recipe's ventAfterRun, or Stop and vent). Returns TRUE when done.
function shutdown(dt) {
  exec.phaseTime += dt;
  if (![PH.PURGE, PH.PUMPDOWN, PH.VENT].includes(S.stepPhase) || exec.shutdownStarted !== unitTimer.started) {
    nextPhase(PH.PURGE); exec.shutdownStarted = unitTimer.started;
  }
  if (S.stepPhase === PH.PURGE) {
    S.statusText = 'Purging: gas off, pumping out';
    if (exec.phaseTime >= SET.purgeTime_s) { nextPhase(PH.PUMPDOWN); vac.request = 'PUMP'; }
  } else if (S.stepPhase === PH.PUMPDOWN) {
    S.statusText = 'Pumping back to base pressure';
    if (S.chamberState === CH.AT_BASE) {
      if (exec.ventAtEnd) { nextPhase(PH.VENT); vac.request = 'VENT'; } else { S.stepPhase = PH.NONE; return true; }
    } else if (vac.request === 'NONE' && S.chamberState !== CH.PUMPING) vac.request = 'PUMP';
  } else {
    S.statusText = 'Venting to atmosphere';
    if (S.chamberState === CH.ATMOSPHERE) { S.stepPhase = PH.NONE; return true; }
  }
  return false;
}

// ---------- pump down / vent / door buttons ----------
function operatorChamberButtons(p) {
  const free = !sequenceRunning() && !T.running;
  if (p.pumpdown && free) { if (S.doorClosed) vac.request = 'PUMP'; else raiseAlarm(20); }
  if (p.vent && free) vac.request = 'VENT';
  if (p.doorOpen) { if (S.atAtmosphere && !S.vacuumValveOpen && free) door.request = 'OPEN'; else raiseAlarm(83); }
  if (p.doorClose) door.request = 'CLOSE';
}

// ---------- vacuum sequence ----------
function vacuumSequence(dt) {
  if (S.unitState === US.ABORTING || S.unitState === US.ABORTED) vac.request = 'NONE';
  vac.timer += dt;
  if (vac.request !== vac.last) { vac.timer = 0; vac.overvent = 0; vac.last = vac.request; }
  if (vac.request === 'PUMP') {
    if (!S.doorClosed) { raiseAlarm(20); vac.request = 'NONE'; }
    S.chamberState = CH.PUMPING;
    if (S.pressure_mbar <= SET.basePressure_mbar) { S.chamberState = CH.AT_BASE; vac.request = 'NONE'; }  // roughing valve stays open
    if (vac.request === 'PUMP' && vac.timer > SET.pumpdownTimeout_s) { raiseAlarm(23); vac.request = 'NONE'; S.chamberState = CH.UNKNOWN; }
  } else if (vac.request === 'VENT') {
    S.chamberState = CH.VENTING;
    if (S.atAtmosphere) vac.overvent += dt;
    if (vac.overvent >= SET.overventTime_s) { vac.request = 'NONE'; S.chamberState = CH.ATMOSPHERE; }
    if (vac.timer > SET.ventTimeout_s) { raiseAlarm(24); vac.request = 'NONE'; S.chamberState = CH.UNKNOWN; }
  } else if (S.atAtmosphere && !S.vacuumValveOpen) {
    S.chamberState = CH.ATMOSPHERE;
  } else if ([US.ABORTING, US.ABORTED].includes(S.unitState) && S.chamberState !== CH.ATMOSPHERE) {
    S.chamberState = CH.UNKNOWN;           // valves closed: vacuum not confirmed
  }
  S.vacuumText = { [CH.UNKNOWN]: 'Chamber state not confirmed', [CH.ATMOSPHERE]: 'At atmosphere', [CH.PUMPING]: 'Pumping down to base pressure',
                   [CH.AT_BASE]: 'At base pressure', [CH.PROCESS]: 'Gas in the chamber', [CH.VENTING]: 'Venting to atmosphere',
                   [CH.LEAK_CHECK]: 'Chamber isolated for leak-up test' }[S.chamberState];
}

// ---------- door (AMCI stepper, positions in pulses) ----------
const DOOR_CLOSED_POS = 142000;
function doorSequence(dt) {
  S.doorFault = SIM.faults.door;
  S.doorCommOk = !SIM.faults.doorComm;
  let speed = 0;
  const maint = S.unitMode === E.UnitMode.MAINTENANCE;
  if (M.doorStop) { door.request = 'NONE'; M.doorStop = false; }
  if (M.doorResetFault) { M.doorResetFault = false; }
  if (S.doorFault || !S.doorCommOk || S.unitState === US.ABORTING) door.request = 'NONE';   // Abort stops the door
  else if (maint && M.doorJogOpen) speed = -SET.doorOpenJogSpeed;
  else if (maint && M.doorJogClose) speed = SET.doorCloseJogSpeed;
  else if (door.request === 'OPEN') {
    speed = -SET.doorOpenJogSpeed; S.doorText = 'Door opening';
    if (S.doorPosition <= 0) door.request = 'NONE';
  } else if (door.request === 'CLOSE') {
    const fast = S.doorPosition < SET.doorInitialClosePulses;
    speed = fast ? SET.doorInitialCloseSpeed : SET.doorCloseJogSpeed;
    S.doorText = fast ? 'Door closing (fast)' : 'Door closing (slow)';
    if (S.doorPosition >= DOOR_CLOSED_POS) door.request = 'NONE';
  }
  S.doorPosition = Math.round(Math.min(DOOR_CLOSED_POS, Math.max(0, S.doorPosition + speed * dt)));
  S.doorMoving = speed !== 0;
  S.doorOpen = S.doorPosition <= 0;
  S.doorClosed = S.doorPosition >= DOOR_CLOSED_POS;
  if (!S.doorMoving) S.doorText = S.doorFault ? 'Door fault: see alarms' : S.doorClosed ? 'Door closed' : S.doorOpen ? 'Door open' : 'Door idle (part open)';
}

// ---------- manual control (as Manual_PRG) ----------
const DEVICES = ['vacuumValve', 'ventValve', 'microwave', 'pressureControl', 'mfc1', 'mfc2', 'mfc3', 'mfc4'];
function manualDevices() {
  const manualMode = S.unitMode === E.UnitMode.MANUAL || S.unitMode === E.UnitMode.MAINTENANCE;
  const free = manualMode && !sequenceRunning() && !T.running && S.unitState !== US.ABORTING;
  for (const name of DEVICES) {
    const d = M[name];
    d.manualAllowed = free;
    const followsAllowed = name === 'microwave' || name === 'pressureControl';
    if (followsAllowed) d.inManual = d.manualAllowed;
    else {
      if (d.pbManual && d.manualAllowed) d.inManual = true;
      if (d.pbAuto || !d.manualAllowed) d.inManual = false;
    }
    if (d.pbOn && d.inManual) {
      if (name === 'microwave' && !(M.pressureControl.isOn && [1, 2, 3, 4].some(i => M['mfc' + i].isOn))) raiseAlarm(60);
      else if (name === 'ventValve' && M.vacuumValve.isOn) { /* interlock: roughing valve open */ }
      else if (name === 'vacuumValve' && M.ventValve.isOn) { /* interlock: vent valve open */ }
      else d.isOn = true;
    }
    if (d.pbOff || !d.inManual) d.isOn = false;
    d.pbAuto = d.pbManual = d.pbOn = d.pbOff = false;      // PLC clears the buttons
  }
  if (M.throttleOpen) throttle.mode = 'OPEN';
  if (M.throttleClose) throttle.mode = 'CLOSE';
  if (M.throttleHalt) throttle.mode = 'HALT';
  if (M.throttleHome) { throttle.mode = 'HOME'; throttle.homing = 0; }
  M.throttleOpen = M.throttleClose = M.throttleHalt = M.throttleHome = false;
}

// ---------- system tests (Maintenance mode) ----------
const test = { phase: 'IDLE', t: 0 };
function systemTests(dt) {
  if (T.abort || (T.running && S.unitMode !== E.UnitMode.MAINTENANCE)) { T.abort = false; T.running = false; test.phase = 'IDLE'; vac.request = 'NONE'; }
  if (T.start) {
    T.start = false;
    if (S.unitMode === E.UnitMode.MAINTENANCE && T.test > 0 && !sequenceRunning()) {
      T.running = true; T.done = false; T.passed = false; T.measured = 0; test.phase = 'PUMP'; test.t = 0;
    }
  }
  if (!T.running) return;
  test.t += dt;
  if (test.phase === 'PUMP') {
    S.statusText = 'Test: pumping down';
    vac.request = 'PUMP';
    if (S.chamberState === CH.AT_BASE) { test.phase = T.test === E.SystemTest.LEAK_UP ? 'SETTLE' : 'GAS'; test.t = 0; }
  } else if (test.phase === 'SETTLE') {
    S.statusText = 'Leak-up: chamber isolated, settling';
    vac.request = 'NONE'; S.chamberState = CH.LEAK_CHECK;
    if (test.t > 5) { test.phase = 'MEASURE'; test.t = 0; leakStart = S.pressure_mbar; }
  } else if (test.phase === 'MEASURE' && T.test === E.SystemTest.LEAK_UP) {
    S.statusText = 'Leak-up: measuring pressure rise';
    S.chamberState = CH.LEAK_CHECK;
    T.measured = (S.pressure_mbar - leakStart) / Math.max(test.t, 0.1) * 60;
    T.limitLow = 0; T.limitHigh = SET.leakAllowed_mbarPerMin;
    if (test.t >= SET.leakCheckTime_s) finishTest();
  } else if (test.phase === 'GAS') {
    S.statusText = 'MFC test: starting gas';
    if (test.t > 5) { test.phase = 'MEASURE'; test.t = 0; }
  } else if (test.phase === 'MEASURE') {
    S.statusText = 'MFC test: measuring';
    if (T.test === E.SystemTest.MFC_FLOW) {
      T.measured = S.mfcFlow_sccm[T.mfc];
      T.limitLow = T.setpoint * (1 - SET.mfcAlarm_pct[T.mfc] / 100); T.limitHigh = T.setpoint * (1 + SET.mfcAlarm_pct[T.mfc] / 100);
    } else {
      T.measured = S.pressure_mbar; T.limitLow = 0.05; T.limitHigh = SET.pressureFullScale_mbar;
    }
    if (test.t >= 10) finishTest();
  }
}
function finishTest() {
  T.running = false; T.done = true; test.phase = 'IDLE';
  T.passed = T.measured >= T.limitLow && T.measured <= T.limitHigh;
  S.statusText = T.passed ? 'Test finished: PASSED' : 'Test finished: FAILED';
}

// ---------- who drives the outputs ----------
function decideOutputs() {
  const st = S.unitState === US.EXECUTE && exec.running ? currentStep() : null;
  const gasPhase = st && [PH.GAS_STAB, PH.POWER_STAB, PH.PROCESS, PH.OVERETCH].includes(S.stepPhase);
  const powerPhase = st && st.powerEnabled && [PH.POWER_STAB, PH.PROCESS, PH.OVERETCH].includes(S.stepPhase);
  const off = [US.ABORTING, US.ABORTED, US.HOLDING, US.HELD].includes(S.unitState);
  // Sequence values first
  out.vacuum = vac.request === 'PUMP' || gasPhase || S.chamberState === CH.AT_BASE || S.chamberState === CH.PROCESS;
  out.vent = vac.request === 'VENT';
  out.mfcOn = [false, false, false, false, false];
  out.mfcSp = [0, 0, 0, 0, 0];
  for (let i = 1; i <= 4; i++) if (gasPhase && st.mfcSp_sccm[i] > 0) { out.mfcOn[i] = true; out.mfcSp[i] = st.mfcSp_sccm[i]; }
  out.pressureCtl = !!gasPhase; out.pressureSp = gasPhase ? st.pressureSp_mbar : 0;
  out.microwave = !!powerPhase; out.powerSp = powerPhase ? st.powerSp_W : 0;
  // System tests
  if (T.running) {
    out.vacuum = test.phase !== 'SETTLE' && !(test.phase === 'MEASURE' && T.test === E.SystemTest.LEAK_UP);
    if (T.test !== E.SystemTest.LEAK_UP && (test.phase === 'GAS' || test.phase === 'MEASURE')) { out.mfcOn[T.mfc] = true; out.mfcSp[T.mfc] = T.setpoint; }
  }
  // Manual control wins for devices in manual
  if (M.vacuumValve.inManual) out.vacuum = M.vacuumValve.isOn;
  if (M.ventValve.inManual) out.vent = M.ventValve.isOn;
  for (let i = 1; i <= 4; i++) if (M['mfc' + i].inManual) { out.mfcOn[i] = M['mfc' + i].isOn; out.mfcSp[i] = M.mfcSp_sccm[i]; }
  if (M.pressureControl.inManual && M.pressureControl.isOn) { out.pressureCtl = true; out.pressureSp = M.pressureSp_mbar; }
  if (M.microwave.inManual && M.microwave.isOn) { out.microwave = true; out.powerSp = Math.min(1000, M.powerSp_W); }
  if (off) { out.mfcOn.fill(false); out.microwave = false; out.pressureCtl = false; }
  if (S.unitState === US.ABORTING || S.unitState === US.ABORTED || !S.safetyOk) { out.vacuum = false; out.vent = false; }
  if (out.vacuum && out.vent) out.vent = false;
  if (!S.safetyOk || SIM.faults.microwave) out.microwave = false;
}

// ---------- simple plant model ----------
function approach(value, target, tau, dt) { return target + (value - target) * Math.exp(-dt / tau); }
function noise(size) { return (Math.random() - 0.5) * size; }
function physics(dt) {
  S.safetyOk = !SIM.faults.estop;
  S.vacuumValveOpen = out.vacuum; S.ventValveOpen = out.vent;
  // Gas
  let totalFlow = 0;
  for (let i = 1; i <= 4; i++) {
    S.mfcOn[i] = out.mfcOn[i]; S.mfcSp_sccm[i] = out.mfcSp[i];
    const target = out.mfcOn[i] ? out.mfcSp[i] * (SIM.faults.mfc[i] ? 0.6 : 1) : 0;
    S.mfcFlow_sccm[i] = Math.max(0, approach(S.mfcFlow_sccm[i], target, 1, dt) + (out.mfcOn[i] ? noise(target * 0.004) : 0));
    totalFlow += S.mfcFlow_sccm[i];
  }
  // Pressure controller and throttle valve
  S.pressureCtlOk = !SIM.faults.pressureCtl;
  S.pressureSp_mbar = out.pressureSp;
  const noThrottle = SET.pressureCtlType === E.PressureCtlType.NO_THROTTLE;   // v4: this machine
  if (noThrottle) { S.throttlePos_pct = 100; S.pressureCtlOk = true; throttle.mode = 'OPEN'; }
  else if (throttle.mode === 'HOME') { throttle.homing += dt; S.throttlePos_pct = Math.min(100, throttle.homing * 10); if (throttle.homing > 10) throttle.mode = 'AUTO'; }
  else if (throttle.mode === 'OPEN') S.throttlePos_pct = approach(S.throttlePos_pct, 100, 1, dt);
  else if (throttle.mode === 'CLOSE') S.throttlePos_pct = approach(S.throttlePos_pct, 0, 1, dt);
  else if (throttle.mode === 'AUTO') {
    const want = out.pressureCtl && S.pressureCtlOk && totalFlow > 0 ? Math.min(100, Math.max(2, totalFlow / Math.max(out.pressureSp, 0.05) / 8)) : 100;
    S.throttlePos_pct = approach(S.throttlePos_pct, want, 0.7, dt);
  }
  if (M.pressureControl.inManual && out.pressureCtl && throttle.mode !== 'AUTO' && throttle.mode !== 'HOME') throttle.mode = 'AUTO';
  // Chamber pressure
  let target;
  if (out.vent) target = ATM_MBAR + 5;
  else if (out.vacuum) {
    const withGas = 0.02 + totalFlow * 0.004 * 100 / Math.max(S.throttlePos_pct, 1);
    target = !noThrottle && out.pressureCtl && S.pressureCtlOk && totalFlow > 0 ? out.pressureSp : withGas;
  } else target = null;
  if (target !== null) S.pressure_mbar = approach(S.pressure_mbar, target, out.vent ? 4 : S.pressure_mbar > 20 ? 6 : 1.5, dt);
  else S.pressure_mbar += (SIM.faults.bigLeak ? 0.5 : 0.03) / 60 * dt + totalFlow * 0.0005 * dt;
  S.pressure_mbar = Math.min(ATM_MBAR, Math.max(0.01, S.pressure_mbar));
  S.atAtmosphere = S.pressure_mbar > 950;
  if (S.chamberState === CH.AT_BASE && S.pressure_mbar > SET.interlockPressure_mbar) S.chamberState = CH.ATMOSPHERE;
  if ((out.pressureCtl || totalFlow > 0) && S.chamberState === CH.AT_BASE && S.unitState === US.EXECUTE) S.chamberState = CH.PROCESS;
  if (S.chamberState === CH.PROCESS && !out.pressureCtl && totalFlow < 1) S.chamberState = CH.AT_BASE;
  // Microwave and plasma
  S.plasmaOn = out.microwave; S.powerSp_W = out.powerSp;
  S.forwardPower_W = Math.max(0, approach(S.forwardPower_W, out.microwave ? out.powerSp : 0, 0.8, dt) + (out.microwave ? noise(out.powerSp * 0.004) : 0));
  // Temperature and endpoint signal (resist clears after about 40 s of plasma)
  S.chamberTemp_C = approach(S.chamberTemp_C, 22 + S.forwardPower_W * 0.06, 90, dt);
  if (S.plasmaOn) processClock += dt;
  const clearAt = SIM.faults.noEndpoint ? 1e9 : 40;
  S.endpointSignal = S.plasmaOn ? 0.3 + 1.1 / (1 + Math.exp((processClock - clearAt) / 6)) + noise(0.004) : 0;
}

// ---------- alarm conditions ----------
function alarmsScan(dt) {
  const runningGas = [1, 2, 3, 4].some(i => S.mfcOn[i]);
  watch(0, !S.safetyOk, 0, dt);
  watch(1, SIM.faults.microwave && (out.powerSp > 0 || S.unitState === US.EXECUTE), 0.5, dt);
  watch(2, S.chamberTemp_C > SET.maxTemp_C, 2, dt);
  watch(3, runningGas && S.pressure_mbar > SET.maxPressureWithGas_mbar && !out.vent && S.chamberState !== CH.PUMPING, 2, dt);
  watch(4, !S.doorClosed && S.pressure_mbar < SET.interlockPressure_mbar, 1, dt);
  watch(5, false, 0, dt);
  const tolerancesOff = M.ignoreTolerances && S.unitMode !== E.UnitMode.AUTO;
  for (let i = 1; i <= 4; i++) {
    const bad = S.mfcOn[i] && S.mfcSp_sccm[i] > 0 && Math.abs(S.mfcFlow_sccm[i] - S.mfcSp_sccm[i]) > S.mfcSp_sccm[i] * SET.mfcAlarm_pct[i] / 100;
    S.mfcFault[i] = bad && (alarm[39 + i] && alarm[39 + i].timer > 1);
    watch(39 + i, bad && !tolerancesOff, SET.mfcAlarmDelay_s[i], dt);
  }
  watch(46, SIM.faults.pressureCtl, 2, dt);
  watch(62, S.plasmaOn && S.stepPhase === PH.PROCESS && !tolerancesOff && Math.abs(S.forwardPower_W - S.powerSp_W) > S.powerSp_W * SET.powerAlarm_pct / 100, SET.powerAlarmDelay_s, dt);
  watch(84, SIM.faults.doorComm, 2, dt);
  watch(85, SIM.faults.door, 0.5, dt);
}

// ---------- start conditions (blocker bits, as Unit_PRG) ----------
function startConditions() {
  const recipe = SIM.recipes[R.selected];
  const hasStep = recipe && recipe.steps.some((s, i) => i > 0 && s.enabled);
  const bits = [
    S.unitMode !== E.UnitMode.AUTO,
    S.unitState !== US.IDLE,
    anyAlarmAtLeast(E.AlarmSeverity.START_INHIBIT),
    !S.safetyOk,
    !S.doorClosed,
    !(R.selected >= 1 && R.selected <= MAX_RECIPES && hasStep),
  ];
  S.startBlockers = bits.reduce((acc, b, i) => acc | (b ? 1 << i : 0), 0);
  S.canStart = S.startBlockers === 0;
}

// ---------- settings ----------
function settingsApply(p) {
  if (!p.applySettings) return;
  if (sequenceRunning()) { S.lastResult = E.CmdResult.ERR_LOCKED; return; }
  const bad = SET.basePressure_mbar <= 0 || SET.pumpdownTimeout_s <= 0 || SET.maxTemp_C <= 0;
  S.lastResult = bad ? E.CmdResult.ERR_INVALID : E.CmdResult.OK;
}

// ---------- recipe manager (as RecipeManager_PRG, same problem texts) ----------
const MAX_POWER_W = 1000;
function recipeProblem(rec) {
  if (!rec.steps.some((s, i) => i > 0 && s.enabled)) return 'No step is enabled';
  for (let step = 1; step <= MAX_STEPS; step++) {
    const s = rec.steps[step];
    if (!s.enabled) continue;
    for (let mfc = 1; mfc <= 4; mfc++)
      if (s.mfcSp_sccm[mfc] < 0 || s.mfcSp_sccm[mfc] > SET.mfcFullScale_sccm[mfc]) return `Step ${step}: gas ${mfc} flow outside 0 to full scale`;
    if (s.pressureSp_mbar <= 0 || s.pressureSp_mbar > SET.pressureFullScale_mbar) return `Step ${step}: pressure must be above 0 and within the controller range`;
    if (s.powerEnabled) {
      if (![1, 2, 3, 4].some(m => s.mfcSp_sccm[m] > 0)) return `Step ${step}: plasma needs at least one gas`;
      if (s.powerSp_W <= 0 || s.powerSp_W > MAX_POWER_W) return `Step ${step}: power must be 1-1000 W`;
    }
    if (s.processTime_s <= 0) return `Step ${step}: process time must be above 0`;
    if (s.endpointDelay_s < 0 || s.overetch_s < 0) return `Step ${step}: a delay or overetch time is negative`;
  }
  return '';
}
function recipeManager() {
  R.editUnsaved = SIM.loaded >= 1 && JSON.stringify(R.edit) !== JSON.stringify(SIM.recipes[SIM.loaded]);
  if (R.command === E.RecipeCmd.NONE) return;
  const cmd = R.command, n = R.number;
  R.problem = '';
  const inRange = n >= 1 && n <= MAX_RECIPES;
  const locked = sequenceRunning();
  if (cmd === E.RecipeCmd.LOAD) {
    if (!inRange) { R.result = E.CmdResult.ERR_INDEX; R.problem = 'Recipe number must be 1-20'; }
    else { R.edit = JSON.parse(JSON.stringify(SIM.recipes[n])); SIM.loaded = n; R.result = E.CmdResult.OK; }
  } else if (cmd === E.RecipeCmd.VALIDATE || cmd === E.RecipeCmd.SAVE) {
    const why = recipeProblem(R.edit);
    if (cmd === E.RecipeCmd.SAVE && !inRange) { R.result = E.CmdResult.ERR_INDEX; R.problem = 'Recipe number must be 1-20'; }
    else if (cmd === E.RecipeCmd.SAVE && locked && n === S.recipeNumber) { R.result = E.CmdResult.ERR_LOCKED; R.problem = 'Can not change the recipe while one is running'; }
    else if (why) { R.result = E.CmdResult.ERR_INVALID; R.problem = why; }
    else {
      if (cmd === E.RecipeCmd.SAVE) { SIM.recipes[n] = JSON.parse(JSON.stringify(R.edit)); R.names[n] = R.edit.name; SIM.loaded = n; }
      R.result = E.CmdResult.OK;
    }
  } else if (cmd === E.RecipeCmd.CLEAR) {
    R.edit = newRecipe(); SIM.loaded = 0; R.result = E.CmdResult.OK;
  } else if (cmd === E.RecipeCmd.SELECT) {
    if (!inRange) { R.result = E.CmdResult.ERR_INDEX; R.problem = 'Recipe number must be 1-20'; }
    else if (locked) { R.result = E.CmdResult.ERR_LOCKED; R.problem = 'Can not change the recipe while one is running'; }
    else if (n === SIM.loaded && R.editUnsaved) { R.result = E.CmdResult.ERR_INVALID; R.problem = `Recipe ${n} has unsaved changes: press Save first`; }
    else if (recipeProblem(SIM.recipes[n])) { R.result = E.CmdResult.ERR_INVALID; R.problem = recipeProblem(SIM.recipes[n]); }
    else { R.selected = n; S.recipeNumber = n; S.recipeName = SIM.recipes[n].name; R.result = E.CmdResult.OK; }
  }
  R.command = E.RecipeCmd.NONE;
}

// ---------- light tower ----------
function lightsAndTexts() {
  S.lightRed = A.activeCount > 0 && A.worstSeverity >= E.AlarmSeverity.START_INHIBIT;
  S.lightGreen = S.unitState === US.EXECUTE;
  S.lightAmber = !S.lightGreen && !S.lightRed;
  S.horn = A.unacked.some(w => w !== 0);
  if (!sequenceRunning()) { S.stepNumber = S.unitState === US.COMPLETE ? S.stepNumber : 0; }
}

// ---------- trend sampling ----------
let trendClock = 0;
function sampleTrend(dtReal) {
  trendClock += dtReal * SIM.speed;
  if (trendClock < 1) return;
  trendClock = 0;
  SIM.trend.push({ t: Date.now(), p: S.pressure_mbar, w: S.forwardPower_W, f: S.mfcFlow_sccm.slice(), c: S.chamberTemp_C, e: S.endpointSignal });
  if (SIM.trend.length > 3600) SIM.trend.shift();
}

makeExampleRecipes();
