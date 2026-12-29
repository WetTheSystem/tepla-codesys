// Live mode: the page talks to the real PLC through hmi/bridge/hmi_bridge.py instead of the simulator.
// It is on only when the page is opened from the bridge (http://127.0.0.1:8080, which adds ?live=1).
// Opened as a plain file, the page still runs on the simulator as before.
//
// - Every value on screen comes from the PLC's GVL_HMI, a few times per second.
// - Every button and entry writes the same GVL_HMI tag the Weintek panel writes.
// - Writes need Arm ticked (bottom left). Abort and alarm Acknowledge always go through.
// - The heartbeat is sent only while Armed (see 3 below).
// - The bridge checks all of this again; the PLC's own interlocks still decide what happens.

const LIVE = new URLSearchParams(location.search).has('live');

const LINK = {
  socket: null,          // WebSocket to the bridge
  bridgeUp: false,       // page is connected to the bridge
  plcUp: false,          // bridge is connected to the PLC
  gotValues: false,      // first PLC values have arrived (no writes before that)
  armed: false,
  armedLeft_s: 0,
  message: '',           // last refused write or link problem, shown in the bar
};

// Copy new values into GVL_HMI without replacing its objects (the screens hold references to them).
function mergeInto(target, source) {
  for (const key of Object.keys(source)) {
    const value = source[key];
    if (value !== null && typeof value === 'object' && target[key] !== null && typeof target[key] === 'object') {
      mergeInto(target[key], value);
    } else if (value !== null) {
      target[key] = value;
    }
  }
}

function sendToBridge(message) {
  if (LINK.socket && LINK.socket.readyState === WebSocket.OPEN) LINK.socket.send(JSON.stringify(message));
}

function connectBridge() {
  LINK.socket = new WebSocket(`ws://${location.host}/ws`);
  LINK.socket.onopen = () => { LINK.bridgeUp = true; LINK.armed = false; drawLinkBar(); };
  LINK.socket.onclose = () => {
    LINK.bridgeUp = false; LINK.plcUp = false; LINK.armed = false; LINK.gotValues = false;
    LINK.message = 'Bridge not running: start hmi_bridge.py'; drawLinkBar();
    setTimeout(connectBridge, 2000);
  };
  LINK.socket.onmessage = event => {
    const m = JSON.parse(event.data);
    if (m.type === 'values') {
      mergeInto(GVL_HMI, m.values);
      LINK.plcUp = true; LINK.gotValues = true;
    } else if (m.type === 'status') {
      LINK.plcUp = m.plcConnected;
      LINK.armedLeft_s = m.armedSecondsLeft;
      LINK.armed = m.armedSecondsLeft > 0;
      if (!m.plcConnected) LINK.message = `PLC not connected (${m.plcUrl}): ${m.plcError || 'connecting'}`;
      if (!m.commandsAllowed) LINK.message = 'Commands are switched off in bridge_config.json (view only)';
    } else if (m.type === 'refused') {
      LINK.message = `Not sent: ${m.path}. ${m.reason}`;
    }
    drawLinkBar();
  };
}

// The bar at the bottom left (not part of the panel)
function drawLinkBar() {
  const bar = document.getElementById('linkBar');
  if (!bar) return;
  const plcText = !LINK.bridgeUp ? 'Bridge offline' : LINK.plcUp ? 'PLC connected' : 'PLC not connected';
  bar.querySelector('#linkState').textContent = plcText;
  bar.querySelector('#linkState').className = LINK.plcUp ? 'ok' : 'bad';
  bar.querySelector('#armBox').checked = LINK.armed;
  bar.querySelector('#armBox').disabled = !LINK.plcUp;
  bar.querySelector('#armLeft').textContent = LINK.armed ? `commands on, ${Math.ceil(LINK.armedLeft_s / 60)} min left` : 'commands off';
  bar.querySelector('#linkMsg').textContent = LINK.message;
}

if (LIVE) {
  // 1. No simulation: the PLC does the work. Trends still sample the live values.
  plcScan = function () {};
  SIM.speed = 1;
  SIM.history.length = 0;

  // 2. Every write the screens make goes to the PLC too.
  const writeLocal = tag;
  tag = function (path, value) {
    if (value !== undefined && LINK.gotValues) sendToBridge({ type: 'write', path, value });
    return writeLocal(path, value);
  };

  // 3. Heartbeat: count up once a second and send it, so the PLC sees the HMI is alive.
  //    It comes from this page, so it stops if the page is closed or freezes. It is sent only
  //    while Armed: the PLC allows hand (Manual) control only while the heartbeat changes
  //    (at least every 5 s), so Disarm or a lost page hands every device back to automatic.
  let heartbeat = 0;
  setInterval(() => {
    if (!LINK.gotValues || !LINK.armed) return;
    heartbeat = (heartbeat + 1) % 32768;
    GVL_HMI.Cmd.heartbeat = heartbeat;
    sendToBridge({ type: 'write', path: 'Cmd.heartbeat', value: heartbeat });
  }, 1000);

  // 4. Alarm history for the Alarms screen, built from the alarm bits as they change.
  let lastActive = null;
  setInterval(() => {
    const now = GVL_HMI.Alarm.active.slice();
    if (lastActive && LINK.gotValues) {
      for (const a of ALARM_LIST) {
        const was = (lastActive[Math.floor(a.n / 16)] >> (a.n % 16)) & 1, is = (now[Math.floor(a.n / 16)] >> (a.n % 16)) & 1;
        if (was !== is) SIM.history.unshift({ time: new Date(), n: a.n, what: is ? 'ON' : 'OFF' });
      }
    }
    if (LINK.gotValues) lastActive = now;
  }, 250);

  // 5. The bar: link state and the Arm switch. The simulator's fault switches don't apply here.
  document.addEventListener('DOMContentLoaded', () => {
    document.title = 'Tepla 300 HMI (LIVE PLC)';
    document.querySelectorAll('#simPanel [data-fault], #simPanel [data-speed]').forEach(e => e.closest('label, div').style.display = 'none');
    const bar = document.createElement('div');
    bar.id = 'linkBar';
    bar.innerHTML = `<b>LIVE PLC</b> <span id="linkState" class="bad">connecting</span>
      <label><input type="checkbox" id="armBox"> Arm</label> <span id="armLeft"></span>
      <span id="linkMsg"></span>`;
    document.body.appendChild(bar);
    bar.querySelector('#armBox').onchange = e => { sendToBridge({ type: 'arm', on: e.target.checked }); LINK.message = ''; };
    setInterval(() => { if (LINK.armed) { LINK.armedLeft_s = Math.max(0, LINK.armedLeft_s - 1); drawLinkBar(); } }, 1000);
    connectBridge();
    drawLinkBar();
  });
}
