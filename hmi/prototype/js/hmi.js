// HMI side of the prototype: what each EBPro object will do, written as plain functions.
// Every object reads or writes a GVL_HMI tag through tag('Path'); the tag name is also in its
// data-tag attribute, so "Show tag names" on the simulator panel shows what to bind in EBPro.

const $ = id => document.getElementById(id);
const US_ = E.UnitState;
let userLevel = 0;            // 0 Operator, 1 Recipe Tech, 2 Engineer, 3 Admin (Weintek security levels)
const LEVEL = { OPERATOR: 0, RECIPE: 1, ENGINEER: 2, ADMIN: 3 };
let lastTouch = Date.now();   // auto logout after 300 s
let current = 'run';
let editStep = 1;             // recipe step on the edit page (1-10)
let recipePage = 0;           // pick list page: 6 recipes per page (1-6, 7-12, 13-18, 19-20)
let alarmView = 'active';
let trendWindow = 600;
let setupPage = null;

// ---------- small helpers ----------
const fmt = (v, d = 1) => (v === undefined || v === null || isNaN(v)) ? '-' : Number(v).toFixed(d);
const mmss = s => `${Math.floor(s / 60)}:${String(Math.floor(s % 60)).padStart(2, '0')}`;
const stateText = (en, v) => (STATE_TEXTS[en] && STATE_TEXTS[en][v]) || String(v);
function press(path) { tag(path, true); }                     // Set ON button: PLC clears it
function setText(id, t) { const e = $(id); if (e && e.textContent !== String(t)) e.textContent = t; }
function show(id, on) { const e = $(id); if (e) e.style.display = on ? '' : 'none'; }
function enable(id, on) { const e = $(id); if (e) e.disabled = !on; }
function running() { return [US_.STARTING, US_.EXECUTE, US_.HOLDING, US_.HELD, US_.UNHOLDING, US_.STOPPING, US_.COMPLETING].includes(GVL_HMI.Sts.unitState); }

// ---------- scale the 1280 x 800 panel to the window ----------
function fit() {
  const k = Math.min(window.innerWidth / 1304, (window.innerHeight - 40) / 824);   // leave a strip for the simulator panel
  const p = $('panel');
  p.style.transform = `scale(${k})`;
  p.style.left = `${Math.max(0, (window.innerWidth - 1280 * k) / 2)}px`;
  p.style.top = '12px';
}
window.addEventListener('resize', fit);

// ---------- popups ----------
function openPopup(id) { $('dim').style.display = 'block'; $(id).style.display = 'block'; }
function closePopups() { $('dim').style.display = 'none'; document.querySelectorAll('.popup').forEach(p => p.style.display = 'none'); clearTimeout(confirmTimer); }

let kp = null;   // keypad in use: {path, min, max, dec}
function openKeypad(path, title, min, max, dec) {
  kp = { path, min, max, dec, text: '' };
  setText('kpTitle', title);
  $('kpLimits').innerHTML = `Now: <b>${fmt(tag(path), dec)}</b> &nbsp; Allowed: ${min} to ${max}`;
  setText('kpDisplay', ''); setText('kpError', '');
  openPopup('popKeypad');
}
function kpKey(k) {
  if (k === 'C') kp.text = '';
  else if (k === '⌫') kp.text = kp.text.slice(0, -1);
  else if (k === 'Cancel') { closePopups(); return; }
  else if (k === 'Enter') {
    const v = parseFloat(kp.text);
    if (isNaN(v) || v < kp.min || v > kp.max) { setText('kpError', `Refused: enter a number from ${kp.min} to ${kp.max}`); return; }
    tag(kp.path, v); closePopups(); return;
  } else if (k === '-') kp.text = kp.text.startsWith('-') ? kp.text.slice(1) : '-' + kp.text;
  else if (kp.text.length < 10) kp.text += k;
  setText('kpDisplay', kp.text); setText('kpError', '');
}
['7', '8', '9', '⌫', '4', '5', '6', 'C', '1', '2', '3', '-', '0', '.', 'Cancel', 'Enter'].forEach(k => {
  const b = document.createElement('button'); b.className = 'btn'; b.textContent = k;
  if (k === 'Enter' || k === 'Cancel') b.style.fontSize = '20px';
  b.onclick = () => kpKey(k); $('kpKeys').appendChild(b);
});

let txPath = null;
function openText(path, title, maxLen) {
  txPath = path; setText('txTitle', title);
  $('txInput').value = tag(path); $('txInput').maxLength = maxLen;
  openPopup('popText'); $('txInput').focus();
}
$('txOk').onclick = () => { tag(txPath, $('txInput').value); closePopups(); };
$('txCancel').onclick = closePopups;

let confirmTimer = null, confirmAction = null;
function confirmThen(text, action) {
  confirmAction = action; setText('cfText', text); openPopup('popConfirm');
  confirmTimer = setTimeout(closePopups, 10000);
}
$('cfYes').onclick = () => { closePopups(); if (confirmAction) confirmAction(); };
$('cfNo').onclick = closePopups;
$('dim').onclick = closePopups;

// Entry fields anywhere: <span class="entry" data-entry="Path" data-min data-max data-dec data-title>
document.addEventListener('click', ev => {
  lastTouch = Date.now();
  const e = ev.target.closest('.entry');
  if (!e || e.classList.contains('locked')) return;
  if (e.dataset.textentry) openText(e.dataset.textentry, e.dataset.title, +e.dataset.max);
  else if (e.dataset.entry) openKeypad(e.dataset.entry, e.dataset.title, +e.dataset.min, +e.dataset.max, +(e.dataset.dec || 0));
});
function entry(path, title, min, max, dec = 1, unit = '', minLevel = 0) {
  return `<span class="entry" data-entry="${path}" data-tag="${path}" data-title="${title}" data-min="${min}" data-max="${max}" data-dec="${dec}" data-level="${minLevel}"></span>` +
         (unit ? ` <span class="unit">${unit}</span>` : '');
}
function refreshEntries(root) {
  root.querySelectorAll('.entry[data-entry]').forEach(e => {
    const v = fmt(tag(e.dataset.entry), +(e.dataset.dec || 0));
    if (e.textContent !== v) e.textContent = v;
    e.classList.toggle('locked', userLevel < +(e.dataset.level || 0) || (e.dataset.lockrun === '1' && running()));
  });
  root.querySelectorAll('.entry[data-textentry]').forEach(e => {
    const v = tag(e.dataset.textentry);
    if (e.textContent !== v) e.textContent = v;
    e.classList.toggle('locked', userLevel < +(e.dataset.level || 0));
  });
}

// ---------- navigation and users ----------
function showScreen(name) {
  const btn = document.querySelector(`.btn.nav[data-screen="${name}"]`);
  if (btn && userLevel < +(btn.dataset.level || 0)) { openPopup('popLogin'); return; }
  current = name;
  document.querySelectorAll('.screen').forEach(s => s.classList.toggle('shown', s.id === 'scr-' + name));
  document.querySelectorAll('.btn.nav').forEach(b => b.classList.toggle('current', b.dataset.screen === name));
  if (name === 'setup') openSetup(null);
  refreshTagLabels();
}
document.querySelectorAll('.btn.nav').forEach(b => b.onclick = () => showScreen(b.dataset.screen));
$('btnUser').onclick = () => openPopup('popLogin');
$('loginCancel').onclick = closePopups;
document.querySelectorAll('[data-login]').forEach(b => b.onclick = () => { userLevel = +b.dataset.login; closePopups(); });
function updateUser() {
  setText('userText', ['Operator', 'Recipe Tech', 'Engineer', 'Admin'][userLevel]);
  document.querySelectorAll('.btn.nav').forEach(b => {
    const locked = userLevel < +(b.dataset.level || 0);
    b.classList.toggle('locked', locked);
    let l = b.querySelector('.lock');
    if (locked && !l) { l = document.createElement('span'); l.className = 'lock'; l.textContent = '🔒'; b.appendChild(l); }
    if (!locked && l) l.remove();
  });
  if (userLevel > 0 && Date.now() - lastTouch > 300000) { userLevel = 0; if (['manual', 'setup'].includes(current)) showScreen('run'); }
}

// ---------- header, alarm bar, footer (every screen) ----------
function updateFrame() {
  const s = GVL_HMI.Sts;
  const banner = $('stateBanner');
  setText('stateText', stateText('E_UnitState', s.unitState));
  banner.className = [US_.EXECUTE, US_.STARTING, US_.UNHOLDING].includes(s.unitState) ? 'c-green'
    : [US_.HOLDING, US_.HELD].includes(s.unitState) ? 'c-amber'
    : [US_.ABORTING, US_.ABORTED].includes(s.unitState) ? 'c-red' : '';
  setText('modeText', stateText('E_UnitMode', s.unitMode));
  $('modeBox').className = s.unitMode === E.UnitMode.AUTO ? '' : 'c-amber';
  // Version and comm checks replace the status line
  const commLost = s.heartbeatEcho !== GVL_HMI.Cmd.heartbeat && Date.now() - lastEchoChange > 5000;
  if (s.interfaceVersion !== HMI_INTERFACE_VERSION) setText('statusText', `HMI and PLC versions do not match (PLC v${s.interfaceVersion}, HMI v${HMI_INTERFACE_VERSION}). Call engineering.`);
  else if (commLost) setText('statusText', 'HMI cannot reach the PLC');
  else setText('statusText', s.statusText);
  const parts = [s.recipeNumber ? `Recipe ${s.recipeNumber}: ${s.recipeName}` : 'No recipe selected'];
  if (running() && s.stepCount) parts.push(`Step ${s.stepNumber} of ${s.stepCount}`, stateText('E_StepPhase', s.stepPhase));
  if (running() && s.stepRemaining_s > 0) parts.push(`${mmss(s.stepRemaining_s)} left`);
  if (running()) parts.push(`run time ${mmss(s.runElapsed_s)}`);
  setText('statusLine2', parts.join('  ·  '));
  setText('clock', new Date().toLocaleTimeString('en-GB'));
  // Alarm bar: newest active alarm and count; flashes while any alarm is unacknowledged
  const a = GVL_HMI.Alarm, bar = $('alarmBar');
  if (a.activeCount > 0) {
    const act = activeAlarms();
    const newest = act.sort((x, y) => (alarm[y.n].timeOn || 0) - (alarm[x.n].timeOn || 0))[0];
    bar.textContent = `${a.activeCount} alarm${a.activeCount > 1 ? 's' : ''}: ${newest ? newest.n + ' ' + newest.text : ''}  (tap for details)`;
    bar.className = a.worstSeverity >= E.AlarmSeverity.START_INHIBIT ? 'on' : 'warn';
    if (GVL_HMI.Sts.horn) bar.classList.add('flash');
  } else { bar.textContent = 'No active alarms'; bar.className = ''; }
  $('towerR').className = 'lamp' + (s.lightRed ? ' bad' : '');
  $('towerA').className = 'lamp' + (s.lightAmber ? ' warn' : '');
  $('towerG').className = 'lamp' + (s.lightGreen ? ' ok' : '');
  updateUser();
}
$('btnAbort').onclick = () => press('Cmd.abort');   // never asks, always enabled

// Alarm n is bit (n MOD 16) of Alarm.active[n / 16], exactly as the Event Log will read it
function alarmBit(words, n) { return (words[Math.floor(n / 16)] >> (n % 16)) & 1; }
function activeAlarms() { return ALARM_LIST.filter(x => alarmBit(GVL_HMI.Alarm.active, x.n)); }

// ---------- 10 RUN ----------
function bowtie(x, y, vertical) {
  const p = vertical ? `M${x - 12} ${y - 14} L${x + 12} ${y - 14} L${x - 12} ${y + 14} L${x + 12} ${y + 14} Z`
                     : `M${x - 15} ${y - 11} L${x - 15} ${y + 11} L${x + 15} ${y - 11} L${x + 15} ${y + 11} Z`;
  return `<path d="${p}" stroke="#333" stroke-width="1.5"/>`;
}
function buildRun() {
  let g = '';
  for (let i = 1; i <= 4; i++) {
    const y = 18 + (i - 1) * 64;
    g += `<g data-tag="Sts.mfcFlow_sccm[${i}] / mfcSp_sccm[${i}] / mfcOn[${i}] / mfcFault[${i}]">
      <text id="gasName${i}" x="8" y="${y + 30}" font-size="18">gas</text>
      <rect x="96" y="${y}" width="250" height="46" fill="var(--panel)" stroke="#444" stroke-width="2" rx="3" filter="url(#sh)" id="gasBox${i}"/>
      <text x="108" y="${y + 31}" font-size="22"><tspan id="gasAct${i}" fill="var(--actual)">0</tspan><tspan font-size="18"> / </tspan><tspan id="gasSp${i}" font-size="18">0</tspan><tspan font-size="15"> sccm</tspan></text>
      <text id="gasWord${i}" x="388" y="${y + 50}" font-size="12" font-weight="700" text-anchor="middle"></text>
      <line x1="346" y1="${y + 23}" x2="430" y2="${y + 23}" stroke="var(--pipe)" stroke-width="4"/>
      <g id="gasValve${i}">${bowtie(388, y + 23, false)}</g></g>`;
  }
  $('gasLines').innerHTML = g;
  $('vacValve').innerHTML = bowtie(660, 382, false);
  // Roughing pump: the PLC has no pump-run signal, so it is drawn running all the time
  document.querySelector('#pumpRotor').classList.add('spin');
  $('ventValve').innerHTML = bowtie(560, 505, false);
  // Commands
  $('btnStart').onclick = () => press('Cmd.start');
  $('btnWhy').onclick = () => openPopup('popWhy');
  $('whyClose').onclick = closePopups;
  $('btnHold').onclick = () => press(GVL_HMI.Sts.unitState === US_.HELD ? 'Cmd.unhold' : 'Cmd.hold');
  $('btnStop').onclick = () => openPopup('popStop');
  $('stopStay').onclick = () => { closePopups(); press('Cmd.stop'); };
  $('stopVent').onclick = () => { closePopups(); press('Cmd.stopAndVent'); };
  $('stopCancel').onclick = closePopups;
  $('btnSkip').onclick = () => confirmThen('End this recipe step now and go to the next one?', () => press('Cmd.skipStep'));
  $('btnReset').onclick = () => press('Cmd.reset');
  $('btnPump').onclick = () => press('Cmd.pumpdown');
  $('btnVent').onclick = () => confirmThen('Vent the chamber to atmosphere?', () => press('Cmd.vent'));
  $('btnDoor').onclick = () => GVL_HMI.Sts.doorClosed || !GVL_HMI.Sts.doorOpen && !GVL_HMI.Sts.doorMoving && GVL_HMI.Sts.doorPosition > 70000
    ? confirmThen('Open the door?', () => press('Cmd.doorOpen')) : press('Cmd.doorClose');
  $('btnSelect').onclick = openPick;
  $('pickCancel').onclick = closePopups;
}
function valveColour(id, open) { $(id).setAttribute('fill', open ? 'var(--green)' : 'var(--valve)'); }
function updateRun() {
  const s = GVL_HMI.Sts, st = GVL_HMI.Set, us = s.unitState;
  for (let i = 1; i <= 4; i++) {
    setText('gasName' + i, st.gasName[i]);
    setText('gasAct' + i, fmt(s.mfcFlow_sccm[i]));
    setText('gasSp' + i, fmt(s.mfcSp_sccm[i]));
    valveColour('gasValve' + i, s.mfcOn[i]);
    const w = $('gasWord' + i);
    w.textContent = s.mfcFault[i] ? 'FAULT' : s.mfcOn[i] ? 'OPEN' : '';
    w.setAttribute('fill', s.mfcFault[i] ? 'var(--red)' : 'var(--green)');
    $('gasBox' + i).setAttribute('opacity', s.mfcOn[i] ? 1 : 0.75);
    $('gasBox' + i).parentNode.style.display = MFC_FITTED[i] ? '' : 'none';   // spare MFC slot: hidden
  }
  show('throttleGraphic', throttleFitted());
  setText('pwrAct', fmt(s.forwardPower_W, 0)); setText('pwrSp', fmt(s.powerSp_W, 0));
  $('plasmaWord').setAttribute('fill', s.plasmaOn ? 'var(--glow)' : '#ddd');
  setText('plasmaWordText', s.plasmaOn ? 'PLASMA ON' : 'PLASMA OFF');
  $('plasma').setAttribute('opacity', s.plasmaOn ? Math.min(1, s.forwardPower_W / Math.max(s.powerSp_W, 1)) * (0.85 + Math.random() * 0.15) : 0);
  setText('pAct', s.pressure_mbar >= 100 ? fmt(s.pressure_mbar, 0) : s.pressure_mbar >= 10 ? fmt(s.pressure_mbar, 1) : fmt(s.pressure_mbar, 2));
  setText('pSp', fmt(s.pressureSp_mbar, 2));
  setText('throttleText', `${fmt(s.throttlePos_pct, 0)} %`);
  setText('pressureCtlWord', s.pressureCtlOk ? '' : 'CTRL FAULT');
  const ang = (s.throttlePos_pct / 100) * 90;
  $('throttleBlade').setAttribute('transform', `rotate(${ang} 582 382)`);
  valveColour('vacValve', s.vacuumValveOpen); valveColour('ventValve', s.ventValveOpen);
  setText('tAct', fmt(s.chamberTemp_C));
  $('tAct').setAttribute('fill', s.chamberTemp_C > st.maxTemp_C ? 'var(--red)' : 'var(--actual)');
  setText('epAct', fmt(s.endpointSignal, 3));
  setText('chamberText', stateText('E_ChamberState', s.chamberState));
  setText('phaseText', running() ? stateText('E_StepPhase', s.stepPhase) : s.vacuumText);
  // Door: slides left as it opens
  const openFrac = 1 - s.doorPosition / 142000;
  $('doorCap').setAttribute('transform', `translate(${-openFrac * 90} 0)`);
  $('doorCap').setAttribute('fill', s.doorFault ? 'var(--red)' : s.doorMoving ? 'var(--amber)' : '#8f8f8f');
  setText('doorText', s.doorText);
  const dw = $('doorWord');
  dw.textContent = s.doorFault ? 'DOOR FAULT' : s.doorClosed ? 'CLOSED' : s.doorOpen ? 'OPEN' : s.doorMoving ? 'MOVING' : 'PART OPEN';
  dw.setAttribute('fill', s.doorFault ? 'var(--red)' : '#111');
  // Buttons: hide or grey out what the PLC would refuse (the PLC still decides)
  const waiting = [US_.IDLE, US_.STOPPED, US_.COMPLETE, US_.ABORTED].includes(us);
  show('btnWhy', waiting && !s.canStart); show('btnStart', !(waiting && !s.canStart));
  enable('btnStart', s.canStart);
  const held = us === US_.HELD;
  $('btnHold').querySelector('span').textContent = held ? 'Unhold' : 'Hold';
  $('btnHold').querySelector('use').setAttribute('href', held ? '#i-play' : '#i-pause');
  enable('btnHold', us === US_.EXECUTE || held);
  enable('btnStop', us === US_.EXECUTE || held);
  enable('btnSkip', us === US_.EXECUTE && userLevel >= LEVEL.ENGINEER);
  enable('btnReset', [US_.STOPPED, US_.ABORTED, US_.COMPLETE].includes(us));
  enable('btnSelect', [US_.IDLE, US_.STOPPED, US_.COMPLETE, US_.ABORTED].includes(us));
  enable('btnPump', !running() && s.doorClosed && s.chamberState !== E.ChamberState.AT_BASE);
  enable('btnVent', !running() && !s.atAtmosphere);
  const doorOpening = !(s.doorClosed || (!s.doorOpen && s.doorPosition > 70000));
  $('btnDoor').querySelector('span').textContent = doorOpening ? 'Close door' : 'Open door';
  enable('btnDoor', doorOpening ? true : s.atAtmosphere && !s.vacuumValveOpen && !running());
  // Start conditions: one lamp per Sts.startBlockers bit (green = met). Full wording is in the "Why" popup.
  let h = '';
  START_BLOCKERS.forEach((txt, bit) => {
    const bad = (s.startBlockers >> bit) & 1;
    h += `<div style="${bad ? 'font-weight:700' : ''}"><span class="lamp ${bad ? 'bad' : 'ok'}"></span>${shortBlocker[bit]}</div>`;
  });
  if ($('blockerList').innerHTML !== h) $('blockerList').innerHTML = h;
  let w = '';
  START_BLOCKERS.forEach((txt, bit) => { if ((s.startBlockers >> bit) & 1) w += `<div><span class="lamp bad"></span>${txt}</div>`; });
  if ($('whyList').innerHTML !== w) $('whyList').innerHTML = w || 'Nothing: Start is allowed.';
}
const shortBlocker = ['Auto mode', 'Idle (press Reset)', 'No alarm blocks Start', 'E-stop and safety OK', 'Door closed', 'Recipe ready'];

function openPick() {
  let h = '';
  for (let n = 1; n <= MAX_RECIPES; n++) {
    const name = GVL_HMI.Recipe.names[n];
    h += `<button class="btn" style="height:74px;justify-content:flex-start;flex-direction:row;gap:10px;font-size:18px;text-align:left" ${name ? '' : 'disabled'} data-pick="${n}">
      <b style="width:34px;text-align:right">${n}</b>${name || '(empty)'}</button>`;
  }
  $('pickList').innerHTML = h;
  $('pickList').querySelectorAll('[data-pick]').forEach(b => b.onclick = () => {
    tag('Recipe.number', +b.dataset.pick); tag('Recipe.command', E.RecipeCmd.SELECT); closePopups();
  });
  openPopup('popPick');
}

// ---------- 20 RECIPES ----------
function recipeCmd(cmd) { tag('Recipe.command', cmd); }
function buildRecipes() {
  $('rcPageUp').onclick = () => { recipePage = Math.max(0, recipePage - 1); };
  $('rcPageDn').onclick = () => { recipePage = Math.min(3, recipePage + 1); };
  $('stepPrev').onclick = () => { editStep = Math.max(1, editStep - 1); buildStepEditor(); };
  $('stepNext').onclick = () => { editStep = Math.min(MAX_STEPS, editStep + 1); buildStepEditor(); };
  $('rcLoad').onclick = () => recipeCmd(E.RecipeCmd.LOAD);
  $('rcValidate').onclick = () => recipeCmd(E.RecipeCmd.VALIDATE);
  $('rcSave').onclick = () => confirmThen(`Save the edit screen as recipe ${GVL_HMI.Recipe.number}? The stored recipe is replaced.`, () => recipeCmd(E.RecipeCmd.SAVE));
  $('rcClear').onclick = () => recipeCmd(E.RecipeCmd.CLEAR);
  $('rcSelect').onclick = () => recipeCmd(E.RecipeCmd.SELECT);
  $('rcVent').onclick = () => { if (userLevel >= LEVEL.RECIPE) tag('Recipe.edit.ventAfterRun', !GVL_HMI.Recipe.edit.ventAfterRun); };
  $('rcName').dataset.textentry = 'Recipe.edit.name'; $('rcName').dataset.title = 'Recipe name (max 31 characters)'; $('rcName').dataset.max = 31; $('rcName').dataset.level = 1;
  $('rcComment').dataset.textentry = 'Recipe.edit.comment'; $('rcComment').dataset.title = 'Comment (max 63 characters)'; $('rcComment').dataset.max = 63; $('rcComment').dataset.level = 1;
  let strip = '';
  for (let n = 1; n <= MAX_STEPS; n++) strip += `<button class="btn small" style="min-width:58px;width:58px;height:62px" data-step="${n}">${n}</button>`;
  $('stepStrip').innerHTML = strip;
  $('stepStrip').querySelectorAll('[data-step]').forEach(b => b.onclick = () => { editStep = +b.dataset.step; buildStepEditor(); });
  buildStepEditor();
}
function buildStepEditor() {
  const p = `Recipe.edit.steps[${editStep}]`;
  const st = GVL_HMI.Set;
  const line = (label, field, cls = '') => `<div class="row ${cls}"><span>${label}</span>${field}</div>`;
  let gas = '';
  for (const i of MFCS)
    gas += line(st.gasName[i], entry(`${p}.mfcSp_sccm[${i}]`, `Step ${editStep}: ${st.gasName[i]} flow (sccm)`, 0, st.mfcFullScale_sccm[i], 1, 'sccm', 1));
  $('stepEditor').innerHTML = `
    <div class="row" style="gap:10px;margin-bottom:8px">
      <b style="font-size:22px;width:80px">Step ${editStep}</b>
      <button class="btn small" id="stepOn" data-tag="${p}.enabled" style="min-width:150px;height:58px"></button>
      <span style="margin-left:14px">Ends on:</span>
      <span id="endModes" class="row" style="gap:6px" data-tag="${p}.endMode"></span>
    </div>
    <div class="cols">
      <div>${gas}</div>
      <div>
        ${line(throttleFitted() ? 'Pressure' : 'Expected pressure', entry(`${p}.pressureSp_mbar`, `Step ${editStep}: ${throttleFitted() ? 'pressure' : 'expected pressure with these flows'} (mbar)`, 0, st.pressureFullScale_mbar, 2, 'mbar', 1))}
        ${line('Pressure alarm after', entry(`${p}.pressureAlarmDelay_s`, `Step ${editStep}: pressure alarm delay (s)`, 1, 600, 0, 's', 1))}
        ${line('Microwave', `<button class="btn small" id="pwrOn" data-tag="${p}.powerEnabled" style="min-width:140px;height:50px;font-size:16px"></button>`)}
        ${line('Power', entry(`${p}.powerSp_W`, `Step ${editStep}: microwave power (W)`, 0, 1000, 0, 'W', 1), 'pwr')}
      </div>
      <div>
        ${line('<span id="timeLabel">Step time</span>', entry(`${p}.processTime_s`, `Step ${editStep}: time (s)`, 0, 36000, 0, 's', 1))}
        ${line('Ignore endpoint first', entry(`${p}.endpointDelay_s`, `Step ${editStep}: ignore endpoint for (s)`, 0, 3600, 0, 's', 1), 'epd')}
        ${line('Flat below', entry(`${p}.endpointSlope_pctPer10s`, `Step ${editStep}: endpoint slope (% per 10 s)`, 0, 100, 1, '%/10s', 1), 'epd-1')}
        ${line('Level', entry(`${p}.endpointLevel`, `Step ${editStep}: endpoint level`, 0, 100, 3, '', 1), 'epd-2')}
        ${line('Change', entry(`${p}.endpointChange_pct`, `Step ${editStep}: endpoint change (%)`, 0, 100, 1, '%', 1), 'epd-3')}
        ${line('Overetch', entry(`${p}.overetch_s`, `Step ${editStep}: overetch (s)`, 0, 3600, 0, 's', 1), 'epd')}
      </div>
    </div>`;
  const modes = [['Time', 0], ['Endpoint flat', 1], ['Endpoint level', 2], ['Endpoint change', 3]];
  $('endModes').innerHTML = modes.map(([t, v]) => `<button class="btn small" style="min-width:120px;height:58px;font-size:16px" data-endmode="${v}">${t}</button>`).join('');
  $('endModes').querySelectorAll('[data-endmode]').forEach(b => b.onclick = () => { if (userLevel >= LEVEL.RECIPE) tag(`${p}.endMode`, +b.dataset.endmode); });
  $('stepOn').onclick = () => { if (userLevel >= LEVEL.RECIPE) tag(`${p}.enabled`, !tag(`${p}.enabled`)); };
  $('pwrOn').onclick = () => { if (userLevel >= LEVEL.RECIPE) tag(`${p}.powerEnabled`, !tag(`${p}.powerEnabled`)); };
  refreshTagLabels();
}
function updateRecipes() {
  const R = GVL_HMI.Recipe, p = `Recipe.edit.steps[${editStep}]`;
  let h = '';
  for (let n = recipePage * 6 + 1; n <= Math.min(MAX_RECIPES, recipePage * 6 + 6); n++)
    h += `<button class="btn" style="width:100%;height:56px;min-width:0;margin-bottom:6px;flex-direction:row;justify-content:flex-start;gap:10px;font-size:18px;${n === R.number ? 'background:#46c3f0' : ''}" data-rc="${n}">
      <b style="width:26px;text-align:right">${n}</b>${R.names[n] || '<span class="muted">(empty)</span>'}${n === R.selected ? ' ★' : ''}</button>`;
  if ($('recipeList').dataset.h !== h) {
    $('recipeList').innerHTML = h; $('recipeList').dataset.h = h;
    $('recipeList').querySelectorAll('[data-rc]').forEach(b => b.onclick = () => { tag('Recipe.number', +b.dataset.rc); recipeCmd(E.RecipeCmd.LOAD); });
  }
  setText('rcNumber', R.number);

  enable('rcPageUp', recipePage > 0); enable('rcPageDn', recipePage < 3);
  const res = R.result;
  $('rcResult').innerHTML = res ? `Result: <span class="word ${res === E.CmdResult.OK ? 'green' : res === E.CmdResult.BUSY ? '' : 'red'}">${stateText('E_CmdResult', res)}</span>` : '';
  setText('rcProblem', R.problem);
  show('rcUnsaved', R.editUnsaved);
  $('rcVent').innerHTML = R.edit.ventAfterRun ? 'After the run:<br><b>VENT</b>' : 'After the run:<br><b>STAY UNDER VACUUM</b>';
  $('rcVent').classList.toggle('manual-state', R.edit.ventAfterRun);
  const step = tag(p);
  const sb = $('stepOn'); sb.textContent = step.enabled ? 'STEP ON' : 'STEP OFF'; sb.classList.toggle('on-state', step.enabled);
  const pb = $('pwrOn'); pb.textContent = step.powerEnabled ? 'ON' : 'OFF (gas only)'; pb.classList.toggle('on-state', step.powerEnabled);
  $('stepEditor').querySelectorAll('.pwr').forEach(e => e.style.visibility = step.powerEnabled ? '' : 'hidden');
  $('endModes').querySelectorAll('[data-endmode]').forEach(b => b.classList.toggle('on-state', +b.dataset.endmode === step.endMode));
  setText('timeLabel', step.endMode === 0 ? 'Step time' : 'Max wait');
  $('stepEditor').querySelectorAll('.epd').forEach(e => e.style.display = step.endMode ? '' : 'none');
  for (let m = 1; m <= 3; m++) $('stepEditor').querySelectorAll('.epd-' + m).forEach(e => e.style.display = step.endMode === m ? '' : 'none');
  $('stepStrip').querySelectorAll('[data-step]').forEach(b => {
    const n = +b.dataset.step;
    b.classList.toggle('on-state', R.edit.steps[n].enabled);
    b.style.outline = n === editStep ? '3px solid #111' : '';
  });
  const eng = userLevel >= LEVEL.RECIPE;   // Recipe Tech and up may edit and save recipes
  enable('rcSave', eng); enable('rcClear', eng);
  refreshEntries($('scr-recipes'));
}

// ---------- 30 ALARMS ----------
function buildAlarms() {
  $('alActive').onclick = () => alarmView = 'active';
  $('alHistory').onclick = () => alarmView = 'history';
  $('alAck').onclick = () => press('Cmd.alarmAck');
  $('alReset').onclick = () => press('Cmd.alarmReset');
}
const sevWord = { WARNING: ['Warning', 'amber'], START_INHIBIT: ['Blocks start', 'amber'], HOLD: ['Hold', 'red'], ABORT: ['Abort', 'red'] };
function updateAlarms() {
  enable('alReset', userLevel >= LEVEL.ENGINEER);
  $('alActive').classList.toggle('on-state', alarmView === 'active');
  $('alHistory').classList.toggle('on-state', alarmView === 'history');
  let h;
  if (alarmView === 'active') {
    h = '<tr><th style="width:96px">Time</th><th style="width:56px">No.</th><th>Alarm</th><th style="width:130px">Severity</th><th>What to check</th></tr>';
    const list = activeAlarms();
    for (const a of list) {
      const unacked = alarmBit(GVL_HMI.Alarm.unacked, a.n);
      const t = alarm[a.n] && alarm[a.n].timeOn ? alarm[a.n].timeOn.toLocaleTimeString('en-GB') : '';
      const [w, c] = sevWord[a.severity] || [a.severity, ''];
      h += `<tr style="${unacked ? 'font-weight:700' : ''}"><td>${t}</td><td>${a.n}</td><td>${a.text}${unacked ? ' <span class="word red">NEW</span>' : ''}</td><td><span class="word ${c}">${w}</span></td><td style="font-size:16px">${a.check}</td></tr>`;
    }
    if (!list.length) h += '<tr><td colspan="5" class="muted">No active alarms</td></tr>';
  } else {
    h = '<tr><th style="width:110px">Time</th><th style="width:70px">Event</th><th style="width:56px">No.</th><th>Alarm</th></tr>';
    for (const e of SIM.history.slice(0, 9)) {
      const a = ALARM_LIST.find(x => x.n === e.n) || { text: '' };
      h += `<tr><td>${e.time.toLocaleTimeString('en-GB')}</td><td>${e.what}</td><td>${e.n}</td><td>${a.text}</td></tr>`;
    }
    if (!SIM.history.length) h += '<tr><td colspan="4" class="muted">No alarms yet</td></tr>';
  }
  if ($('alarmTable').dataset.h !== h) { $('alarmTable').innerHTML = h; $('alarmTable').dataset.h = h; }
}

// ---------- 40 TRENDS ----------
const pens = [
  { key: 'p', name: 'Pressure (mbar)', colour: '#00008b', on: true },
  { key: 'w', name: 'Power (W)', colour: '#9b30d9', on: true },
  { key: 'f1', name: 'Gas 1 (sccm)', colour: '#2e9b46', on: true },
  { key: 'f2', name: 'Gas 2 (sccm)', colour: '#0f8a8a', on: false },
  { key: 'f3', name: 'Gas 3 (sccm)', colour: '#8a6d0f', on: false },
  { key: 'f4', name: 'Gas 4 (sccm)', colour: '#c0570e', on: false },
  { key: 'c', name: 'Temperature (°C)', colour: '#d52b1e', on: false },
  { key: 'e', name: 'Endpoint', colour: '#111', on: true },
];
function buildTrends() {
  $('trendPens').innerHTML = pens.map((p, i) => `<button class="btn small" style="width:236px;margin-bottom:8px;height:52px;flex-direction:row;gap:10px;justify-content:flex-start" data-pen="${i}"><span style="width:26px;height:10px;background:${p.colour};outline:2px solid #fff"></span>${p.name}</button>`).join('');
  $('trendPens').querySelectorAll('[data-pen]').forEach(b => b.onclick = () => { pens[+b.dataset.pen].on = !pens[+b.dataset.pen].on; });
  document.querySelectorAll('[data-win]').forEach(b => b.onclick = () => trendWindow = +b.dataset.win);
}
function penValue(p, s) { return p.key[0] === 'f' ? s.f[+p.key[1]] : s[p.key]; }
function updateTrends() {
  $('trendPens').querySelectorAll('[data-pen]').forEach(b => b.classList.toggle('on-state', pens[+b.dataset.pen].on));
  document.querySelectorAll('[data-win]').forEach(b => b.classList.toggle('on-state', +b.dataset.win === trendWindow));
  const cv = $('trendCanvas'), g = cv.getContext('2d'), W = cv.width, H = cv.height, L = 50, B = 30;
  g.clearRect(0, 0, W, H);
  g.strokeStyle = '#ddd'; g.fillStyle = '#555'; g.font = '13px Segoe UI, Arial';
  for (let i = 0; i <= 5; i++) { const y = 10 + (H - B - 10) * i / 5; g.beginPath(); g.moveTo(L, y); g.lineTo(W - 10, y); g.stroke(); g.fillText(`${100 - i * 20}%`, 8, y + 4); }
  const samples = SIM.trend.filter(s => s.t >= Date.now() - trendWindow * 1000 / SIM.speed);
  for (let i = 0; i <= 6; i++) { const x = L + (W - L - 10) * i / 6; g.beginPath(); g.moveTo(x, 10); g.lineTo(x, H - B); g.stroke(); g.fillText(`-${Math.round(trendWindow * (6 - i) / 6)} s`, x - 18, H - 10); }
  const logP = $('trendLog').checked;
  for (const p of pens) {
    if (!p.on || !samples.length) continue;
    let max = Math.max(...samples.map(s => penValue(p, s)), 1e-6);
    g.strokeStyle = p.colour; g.lineWidth = 2; g.beginPath();
    samples.forEach((s, i) => {
      const x = L + (W - L - 10) * (1 - (Date.now() - s.t) / (trendWindow * 1000 / SIM.speed));
      let f = penValue(p, s) / max;
      if (p.key === 'p' && logP) f = (Math.log10(Math.max(s.p, 0.01)) + 2) / 5.01;   // 0.01 to 1013 mbar
      const y = H - B - f * (H - B - 10);
      i ? g.lineTo(x, y) : g.moveTo(x, y);
    });
    g.stroke();
    g.fillStyle = p.colour; g.fillText(`${p.name}: ${fmt(penValue(p, samples[samples.length - 1]), p.key === 'e' ? 3 : 1)} (100% = ${fmt(max, 1)})`, L + 8, 26 + pens.filter(q => q.on).indexOf(p) * 18);
  }
}

// v4: this machine has no throttle valve and only MFC 1-2. Hide what is not fitted.
function throttleFitted() { return GVL_HMI.Set.pressureCtlType !== E.PressureCtlType.NO_THROTTLE; }
function rowFitted(r) {
  if (typeof r[1] === 'number') return MFC_FITTED[r[1]];
  return r[0] !== 'pressureControl' || throttleFitted();
}

// ---------- 50 MANUAL ----------
const manualRows = [
  ['vacuumValve', 'Roughing valve', null, true],
  ['ventValve', 'Vent valve', null, true],
  ['pressureControl', 'Pressure control', ['Manual.pressureSp_mbar', 'Pressure (mbar)', 0, 10, 2, 'mbar'], false],
  ['microwave', 'Microwave', ['Manual.powerSp_W', 'Power (W)', 0, 1000, 0, 'W'], false],
  ['mfc1', 1], ['mfc2', 2], ['mfc3', 3], ['mfc4', 4],
];
function buildManual() {
  document.querySelectorAll('[data-mode]').forEach(b => b.onclick = () => {
    if (+b.dataset.mode === 3 && userLevel < LEVEL.ADMIN) { openPopup('popLogin'); return; }
    if (userLevel < LEVEL.ENGINEER) { openPopup('popLogin'); return; }
    tag('Cmd.modeRequest', +b.dataset.mode);
  });
  document.querySelectorAll('[data-manbtn]').forEach(b => { b.dataset.tag = 'Manual.' + b.dataset.manbtn; b.onclick = () => press('Manual.' + b.dataset.manbtn); });
  $('btnIgnoreTol').onclick = () => tag('Manual.ignoreTolerances', !GVL_HMI.Manual.ignoreTolerances);
  // Hold-to-jog: TRUE only while pressed (Momentary)
  for (const [id, path] of [['jogOpen', 'Manual.doorJogOpen'], ['jogClose', 'Manual.doorJogClose']]) {
    const b = $(id);
    b.onpointerdown = () => tag(path, true);
    b.onpointerup = b.onpointerleave = () => tag(path, false);
  }
  let h = '<tr><th style="width:230px">Device</th><th style="width:206px">Control</th><th style="width:186px">Output</th><th>Setpoint</th></tr>';
  for (const r of manualRows) {
    const dev = r[0], isMfc = typeof r[1] === 'number', i = r[1];
    const name = isMfc ? `<span id="mn${i}"></span>` : r[1];
    const sp = isMfc ? entry(`Manual.mfcSp_sccm[${i}]`, `Manual flow gas ${i} (sccm)`, 0, GVL_HMI.Set.mfcFullScale_sccm[i], 1, 'sccm') : r[2] ? entry(...r[2]) : '';
    const hasAutoManual = isMfc || r[3];
    const b = (act, text, w) => `<button class="btn small" style="min-width:${w}px;width:${w}px;height:46px;font-size:17px" data-dev="${dev}" data-act="${act}">${text}</button>`;
    h += `<tr id="mr-${dev}" data-tag="Manual.${dev}" style="height:51px"><td style="font-size:18px;padding:2px 8px">${name}<br><span class="muted" style="font-size:13px" id="ml-${dev}"></span></td>
      <td style="padding:2px 6px">${hasAutoManual ? b('pbAuto', 'Auto', 92) + ' ' + b('pbManual', 'Manual', 92) : '<span class="muted" style="font-size:14px">follows mode</span>'}</td>
      <td style="padding:2px 6px">${b('pbOn', 'On', 82)} ${b('pbOff', 'Off', 82)}</td>
      <td style="padding:2px 6px" class="mansp">${sp}</td></tr>`;
  }
  $('manualTable').innerHTML = h;
  $('manualTable').querySelectorAll('[data-act]').forEach(b => b.onclick = () => press(`Manual.${b.dataset.dev}.${b.dataset.act}`));
}
function updateManual() {
  const M = GVL_HMI.Manual, s = GVL_HMI.Sts;
  document.querySelectorAll('[data-mode]').forEach(b => b.classList.toggle('on-state', +b.dataset.mode === s.unitMode));
  setText('maintLock', userLevel < LEVEL.ADMIN ? '🔒' : '');
  $('btnIgnoreTol').textContent = `Ignore tolerances: ${M.ignoreTolerances ? 'ON' : 'OFF'}`;
  $('btnIgnoreTol').classList.toggle('manual-state', M.ignoreTolerances);
  show('ignoreBanner', M.ignoreTolerances);
  for (let i = 1; i <= 4; i++) setText('mn' + i, `Gas ${i}: ${GVL_HMI.Set.gasName[i]}`);
  for (const r of manualRows) {
    const d = M[r[0]];
    $('mr-' + r[0]).style.display = rowFitted(r) ? '' : 'none';
    $('mr-' + r[0]).style.opacity = d.manualAllowed ? 1 : 0.55;
    // The PLC refuses On while an interlock is missing, and a lost interlock turns it off:
    // press On again once the cause is gone.
    setText('ml-' + r[0], !d.manualAllowed ? 'locked by sequence or mode'
      : d.inManual && !d.isOn ? 'MANUAL, off (On needs interlocks OK)' : d.inManual ? 'MANUAL, on' : 'auto');
    $('manualTable').querySelectorAll(`[data-dev="${r[0]}"]`).forEach(b => {
      const a = b.dataset.act;
      b.disabled = !d.manualAllowed || ((a === 'pbOn' || a === 'pbOff') && !d.inManual);
      b.classList.toggle('manual-state', a === 'pbManual' && d.inManual);
      b.classList.toggle('on-state', (a === 'pbOn' && d.isOn) || (a === 'pbAuto' && !d.inManual && d.manualAllowed));
    });
  }
  setText('manThrottle', fmt(s.throttlePos_pct, 0));
  show('manThrottlePanel', throttleFitted());
  setText('manDoorText', s.doorText); setText('manDoorPos', s.doorPosition);
  const maint = s.unitMode === E.UnitMode.MAINTENANCE;
  enable('jogOpen', maint); enable('jogClose', maint);
  refreshEntries($('scr-manual'));
}

// ---------- 60 SETUP menu and pages ----------
const setupPages = [
  ['settings', '61 Settings', 2], ['pressure', '62 Pressure control', 3], ['door', '63 Door setup', 3],
  ['tests', '64 System tests', 2], ['scaling', '65 Analog scaling', 3], ['about', '66 Users and about', 3],
];
function openSetup(page) {
  setupPage = page;
  show('setupMenu', !page); show('setupPage', !!page);
  if (!page) {
    $('setupMenu').innerHTML = setupPages.map(([k, t, lvl]) =>
      `<button class="btn" style="width:350px;height:110px;font-size:24px" data-setup="${k}" data-level="${lvl}">${t}${userLevel < lvl ? '<span class="lock">🔒</span>' : ''}</button>`).join('');
    $('setupMenu').querySelectorAll('[data-setup]').forEach(b => b.onclick = () => userLevel >= +b.dataset.level ? openSetup(b.dataset.setup) : openPopup('popLogin'));
  } else {
    $('setupPage').innerHTML = `<div class="row" style="gap:14px;margin-bottom:10px"><button class="btn small" id="setupBack">◀ Setup</button><h2 style="margin:0;font-weight:400">${setupPages.find(p => p[0] === page)[1]}</h2><span style="flex:1"></span><span id="applyResult" style="font-size:18px"></span>${pagesWithApply.includes(page) ? applyBtn : ''}</div>` + setupBuilders[page]();
    $('setupBack').onclick = () => openSetup(null);
    if (setupAfter[page]) setupAfter[page]();
  }
  refreshTagLabels();
}
// A settings field: label, entry, unit, hint (the tag comment)
const fld = (path, label, min, max, dec, unit, hint) =>
  `<div class="row" style="gap:8px;height:62px"><span style="width:200px;font-size:18px">${label}</span>${entry('Set.' + path, label, min, max, dec, unit)}<span class="muted" style="font-size:14px;width:170px;margin-left:4px;line-height:1.15">${hint}</span></div>`;
const applyBtn = `<button class="btn small" id="btnApply" data-tag="Cmd.applySettings (confirm)">Apply</button>`;
const pagesWithApply = ['settings', 'pressure', 'door'];
const setupBuilders = {
  settings: () => `<div style="display:grid;grid-template-columns:1fr 1fr;gap:0 20px;height:440px;overflow:hidden;font-size:18px">
     <div><h3>Vacuum</h3>
       ${fld('basePressure_mbar', 'Base pressure', 0.01, 10, 2, 'mbar', 'pumpdown is done below this')}
       ${fld('pumpdownTimeout_s', 'Pumpdown timeout', 10, 3600, 0, 's', 'alarm if base not reached')}
       ${fld('ventTimeout_s', 'Vent timeout', 10, 3600, 0, 's', 'alarm if atmosphere not reached')}
       ${fld('overventTime_s', 'Overvent', 0, 60, 0, 's', 'keep venting after ATM switch')}
       ${fld('purgeTime_s', 'Purge after recipe', 0, 600, 0, 's', 'pump-out time')}
     </div>
     <div><h3>Gas, power, temperature</h3>
       ${fld('pressureStab_pct', 'Pressure stable within', 1, 50, 0, '%', 'of setpoint')}
       ${fld('pressureStabTime_s', '...for', 0, 120, 0, 's', '')}
       ${fld('pressureAlarm_pct', 'Pressure alarm band', 1, 100, 0, '%', 'during a step, around expected')}
       ${fld('powerAlarm_pct', 'Power tolerance', 1, 50, 0, '%', 'alarm outside this')}
       ${fld('powerAlarmDelay_s', 'Power alarm after', 0, 120, 0, 's', '')}
       ${fld('maxTemp_C', 'Max chamber temp', 20, 300, 0, '°C', 'abort above this')}
     </div></div>`,
  pressure: () => `<div style="font-size:20px;display:flex;flex-direction:column;gap:14px">
     <div class="row" style="gap:12px" data-tag="Set.pressureCtlType"><span style="width:230px">Controller fitted</span>
       <button class="btn small" data-pct="0" style="min-width:250px">MKS T2BA (RS-232)</button><button class="btn small" data-pct="1" style="min-width:190px">Analog</button><button class="btn small" data-pct="2" style="min-width:190px">None</button></div>
     ${fld('pressureFullScale_mbar', 'Pressure gauge range', 0.1, 1000, 1, 'mbar', 'full scale')}
     <div class="row throttle-only" style="gap:12px"><span style="width:230px">Throttle valve</span>
       <button class="btn small" data-manbtn="throttleOpen">Open</button><button class="btn small" data-manbtn="throttleClose">Close</button>
       <button class="btn small" data-manbtn="throttleHalt">Halt</button><button class="btn small" data-manbtn="throttleHome">Home</button></div>
     <div class="throttle-only">Position <span class="val big" id="spThrottle">0</span> % &nbsp; Controller: <span id="spCtlOk"></span></div>
     <div id="noThrottleNote" class="muted" style="font-size:18px">No throttle valve: gas flow alone sets the pressure. The PLC only checks it against each step's expected pressure.</div></div>`,
  door: () => `<div style="display:grid;grid-template-columns:1fr 1fr;gap:0 20px;font-size:18px">
     <div>${fld('doorOpenJogSpeed', 'Open speed', 100, 20000, 0, 'pulse/s', 'jog open')}
          ${fld('doorCloseJogSpeed', 'Final close speed', 100, 20000, 0, 'pulse/s', 'slow close to the switch')}
          ${fld('doorInitialCloseSpeed', 'Fast close speed', 100, 20000, 0, 'pulse/s', '')}
          ${fld('doorInitialClosePulses', 'Fast close distance', 0, 500000, 0, 'pulses', 'then slow')}
          ${fld('doorAlarmDelay_s', 'Door alarm after', 5, 600, 0, 's', '')}</div>
     <div style="font-size:20px;line-height:1.8"><span id="dsText"></span><br>Position <span class="val" id="dsPos"></span> pulses<br>Drive talking: <span id="dsComm"></span><br>
       <span class="muted" style="font-size:16px">Jog buttons are on the Manual screen (Maintenance mode).</span></div></div>`,
  tests: () => `<div style="display:grid;grid-template-columns:560px 1fr;gap:20px;font-size:20px">
     <div style="display:flex;flex-direction:column;gap:12px">
       <div class="row" style="gap:8px" data-tag="Test.test"><span style="width:90px">Test</span>
         <button class="btn small" data-test="1">Leak-up</button><button class="btn small" data-test="2">MFC flow</button><button class="btn small" data-test="3">MFC pressure</button></div>
       <div class="row" style="gap:8px" data-tag="Test.mfc"><span style="width:90px">MFC</span>
         ${MFCS.map(i => `<button class="btn small" data-tmfc="${i}" style="min-width:100px;font-size:16px">${GVL_HMI.Set.gasName[i]}</button>`).join('')}</div>
       <div class="row" style="gap:8px"><span style="width:90px">Flow</span>${entry('Test.setpoint', 'Test flow (sccm)', 1, 500, 0, 'sccm')}</div>
       <div class="row" style="gap:12px"><button class="btn go" id="testStart" data-tag="Test.start (confirm)">Start test</button><button class="btn" id="testAbort" data-tag="Test.abort">Abort test</button></div>
       <div class="muted" style="font-size:16px">Maintenance mode only (Manual screen, Admin).</div>
     </div>
     <div class="panel" style="position:relative;height:330px" data-tag="Test.running / done / passed / measured / limitLow / limitHigh">
       <h3>Result</h3><div id="testState" style="font-size:22px"></div>
       <div id="testVerdict" style="font-size:64px;font-weight:800;margin:10px 0"></div>
       <div style="font-size:22px">Measured <span class="val" id="testMeas"></span><br><span id="testLimits">Pass from <span id="testLo"></span> to <span id="testHi"></span></span><span id="testNoLimits" class="muted">No pass limits for this test: measured value only</span></div>
     </div></div>`,
  scaling: () => `<div style="font-size:22px;line-height:1.6;max-width:900px">Analog scaling stays in CODESYS for now: the values are guesses until the hardware is on the bench.
     <br><span class="muted">GVL_HMI v3 has no scaling tags. This page will get them in a later contract version.</span></div>`,
  about: () => `<div style="font-size:21px;line-height:1.9">HMI project: Tepla 300 prototype (HTML), tag contract GVL_HMI v${HMI_INTERFACE_VERSION}<br>
     PLC reports interface version: <b id="abVer"></b><br>Heartbeat echo: <span id="abHb"></span> &nbsp; HMI comm OK (PLC side): <span id="abComm"></span><br>
     PLC: AutomationDirect P2CDS-622, CODESYS V3 (Ethernet) driver, TCP 11740<br>
     <span class="muted">Users: Operator (no login), Engineer, Admin. Auto logout after 300 s.</span></div>`,
};
const setupAfter = {
  settings: wireApply, door: wireApply,
  pressure: () => {
    wireApply();
    document.querySelectorAll('[data-pct]').forEach(b => b.onclick = () => tag('Set.pressureCtlType', +b.dataset.pct));
    document.querySelectorAll('#setupPage [data-manbtn]').forEach(b => { b.dataset.tag = 'Manual.' + b.dataset.manbtn; b.onclick = () => press('Manual.' + b.dataset.manbtn); });
  },
  tests: () => {
    document.querySelectorAll('[data-test]').forEach(b => b.onclick = () => tag('Test.test', +b.dataset.test));
    document.querySelectorAll('[data-tmfc]').forEach(b => b.onclick = () => tag('Test.mfc', +b.dataset.tmfc));
    $('testStart').onclick = () => confirmThen('Start the system test? The chamber will pump down.', () => press('Test.start'));
    $('testAbort').onclick = () => press('Test.abort');
  },
};
function wireApply() { $('btnApply').onclick = () => confirmThen('Check and save these settings?', () => press('Cmd.applySettings')); }
function updateSetup() {
  if (!setupPage) return;
  const s = GVL_HMI.Sts, T = GVL_HMI.Test;
  refreshEntries($('setupPage'));
  const r = s.lastResult;
  if ($('applyResult')) $('applyResult').innerHTML = r ? `Last command: <span class="word ${r === E.CmdResult.OK ? 'green' : 'red'}">${stateText('E_CmdResult', r)}</span>` : '';
  if (setupPage === 'pressure') {
    document.querySelectorAll('[data-pct]').forEach(b => b.classList.toggle('on-state', +b.dataset.pct === GVL_HMI.Set.pressureCtlType));
    setText('spThrottle', fmt(s.throttlePos_pct, 0));
    document.querySelectorAll('.throttle-only').forEach(x => x.style.display = throttleFitted() ? '' : 'none');
    show('noThrottleNote', !throttleFitted());
    $('spCtlOk').innerHTML = s.pressureCtlOk ? '<span class="word green">OK</span>' : '<span class="word red">NOT ANSWERING</span>';
  }
  if (setupPage === 'door') {
    setText('dsText', s.doorText); setText('dsPos', s.doorPosition);
    $('dsComm').innerHTML = s.doorCommOk ? '<span class="word green">YES</span>' : '<span class="word red">NO</span>';
  }
  if (setupPage === 'tests') {
    const maint = s.unitMode === E.UnitMode.MAINTENANCE;
    document.querySelectorAll('[data-test]').forEach(b => b.classList.toggle('on-state', +b.dataset.test === T.test));
    document.querySelectorAll('[data-tmfc]').forEach(b => b.classList.toggle('on-state', +b.dataset.tmfc === T.mfc));
    enable('testStart', maint && T.test > 0 && !T.running); enable('testAbort', T.running);
    setText('testState', T.running ? s.statusText : T.done ? 'Finished' : maint ? 'Ready' : 'Needs Maintenance mode');
    const v = $('testVerdict');
    // Both limits 0 = the PLC gives no pass band for this test: show the measured value only
    const noLimits = T.limitLow === 0 && T.limitHigh === 0;
    v.textContent = T.done && !noLimits ? (T.passed ? 'PASS' : 'FAIL') : T.running ? '...' : '';
    show('testLimits', !noLimits); show('testNoLimits', noLimits && (T.done || T.running));
    v.style.color = T.passed ? 'var(--green)' : 'var(--red)';
    const dec = T.test === E.SystemTest.MFC_FLOW ? 1 : 3;
    setText('testMeas', T.running || T.done ? fmt(T.measured, dec) : '-'); setText('testLo', fmt(T.limitLow, dec)); setText('testHi', fmt(T.limitHigh, dec));
  }
  if (setupPage === 'about') { setText('abVer', s.interfaceVersion); setText('abHb', s.heartbeatEcho); setText('abComm', s.hmiCommOk ? 'yes' : 'no'); }
}

// ---------- tag view ----------
function refreshTagLabels() {
  document.querySelectorAll('.tagLabel').forEach(l => l.remove());
  if (!$('showTags').checked) return;
  const panel = $('panel'), pr = panel.getBoundingClientRect(), k = pr.width / 1280;
  const seen = new Set();
  document.querySelectorAll('#panel [data-tag]').forEach(el => {
    const r = el.getBoundingClientRect();
    if (!r.width || !r.height || el.closest('.screen:not(.shown)') || el.closest('.popup') && el.closest('.popup').style.display !== 'block') return;
    const key = `${Math.round(r.left)},${Math.round(r.top)}`;
    if (seen.has(key)) return; seen.add(key);
    const l = document.createElement('div');
    l.className = 'tagLabel'; l.textContent = el.dataset.tag;
    l.style.left = `${(r.left - pr.left) / k}px`; l.style.top = `${(r.top - pr.top) / k}px`;
    panel.appendChild(l);
  });
}
$('showTags').onchange = refreshTagLabels;

// ---------- simulator panel ----------
document.querySelectorAll('[data-speed]').forEach(b => b.onclick = () => { SIM.speed = +b.dataset.speed; setText('speedText', `now x${SIM.speed}`); });
document.querySelectorAll('[data-fault]').forEach(c => c.onchange = () => {
  const f = c.dataset.fault;
  if (f.startsWith('mfc')) SIM.faults.mfc[+f[3]] = c.checked; else SIM.faults[f] = c.checked;
});
setText('speedText', 'now x1');

// ---------- main loop ----------
let lastEcho = -1, lastEchoChange = Date.now(), lastHb = Date.now(), lastScan = performance.now();
function loop() {
  const now = performance.now(), dt = Math.min(0.5, (now - lastScan) / 1000); lastScan = now;
  if (Date.now() - lastHb >= 1000) { GVL_HMI.Cmd.heartbeat = (GVL_HMI.Cmd.heartbeat + 1) % 65536; lastHb = Date.now(); }   // macro Heartbeat_1s
  plcScan(dt); sampleTrend(dt);
  if (GVL_HMI.Sts.heartbeatEcho !== lastEcho) { lastEcho = GVL_HMI.Sts.heartbeatEcho; lastEchoChange = Date.now(); }
  updateFrame();
  if (current === 'run') updateRun();
  if (current === 'recipes') updateRecipes();
  if (current === 'alarms') updateAlarms();
  if (current === 'trends') updateTrends();
  if (current === 'manual') updateManual();
  if (current === 'setup') updateSetup();
}

buildRun(); buildRecipes(); buildAlarms(); buildTrends(); buildManual();
tag('Recipe.command', E.RecipeCmd.LOAD);   // show recipe 1 on the edit page
fit(); showScreen('run');
setInterval(loop, 100);
setInterval(() => { if ($('showTags').checked) refreshTagLabels(); }, 1000);
