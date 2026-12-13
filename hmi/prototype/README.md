# Tepla HMI prototype (HTML5)

A working copy of the Weintek HMI that runs in a browser, so screens can be tried and changed in
code before they are built in EasyBuilder Pro. Open `index.html` in Chrome or Edge (no server needed).

- **Panel size**: 1280 × 800, the cMT3108XH. The page scales it to the window.
- **Look**: taken from Thomas's EBPro demo (`stspecvd_weintek.cmtp`): grey raised buttons, grey
  instrument boxes with a hard shadow, measured values in navy and setpoints in black.
- **Tags**: every object reads or writes a real `GVL_HMI` v3 tag (`js/tags.js` mirrors
  `plc/src/contract`). On the simulator panel (bottom right), tick **Show tag names** to see the
  tag behind each object. That is the binding to use in EBPro.
- **Simulated PLC** (`js/plc_sim.js`): it plays the PLC so every button does something. Its status
  texts, alarm numbers, start blockers and recipe check messages match `plc/src/logic`. It is a
  stand-in, not the PLC logic. The simulator panel also sets speed (x1/x5/x20) and injects faults
  (E-stop, MFC low flow, door fault and others).
- **Users**: tap the user button to pick Operator, Recipe Tech, Engineer or Admin. There are no
  passwords here; the panel uses Weintek accounts. Recipe Tech can edit, save and run recipes but
  not Manual, Settings or Setup.

## Files

| File | What it is |
|---|---|
| `index.html` | the screens: header, alarm bar, Run, Recipes, Alarms, Trends, Manual, Setup, popups |
| `css/hmi.css` | colours and sizes (the demo's style in one place) |
| `js/tags.js` | GVL_HMI v3 with the same names, nesting and [0..n] arrays |
| `js/data.js` | alarm list and enum texts, generated: `python3 tools/hmi_proto_data.py hmi/prototype/js/data.js docs/alarms.csv hmi/spec/state_texts.csv` |
| `js/plc_sim.js` | the simulated PLC |
| `js/hmi.js` | what each HMI object does |

## Differences from `hmi/spec/hmi_spec.md`, to settle before building in EBPro

- Abort sits in the header (top right, like the demo's top bar), not the footer.
- Run screen: the process values are on the chamber picture (demo style), not in a table.
- Run and chamber commands are grouped as **Process** and **Chamber**, like the demo's
  **Process** and **Loadlock** groups.
- Some buttons and entry fields are smaller than the spec's 130 × 90 and 170 × 70 minimums, to
  fit one recipe step or all eight manual devices on one screen: about 46-64 px high.
  Check them with gloves on the real panel.
