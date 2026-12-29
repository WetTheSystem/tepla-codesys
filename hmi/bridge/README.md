# HMI bridge: the HTML5 HMI on the real PLC

`hmi_bridge.py` lets the HTML5 HMI in `hmi/prototype` run against the real PLC. It runs on the
bench laptop, talks to the PLC's Modbus TCP server and serves the page at http://127.0.0.1:8080.

```
browser (this laptop only)  <--WebSocket-->  hmi_bridge.py  <--Modbus TCP-->  PLC registers <--copy POU--> GVL_HMI
```

The P2CDS-622 can't publish symbols (no Symbol Configuration, so no OPC UA and no Weintek CODESYS
driver). GVL_HMI is laid out in Modbus registers instead: `docs/hmi_modbus_map.md`, made by
`tools/hmi_modbus_map.py`. `modbus_map.json` here is the same map for the bridge. The Weintek panel
is meant to use the same map.

## Safety limits (read this before wiring is connected)

| Limit | Where it is enforced |
|---|---|
| The page opens only on this laptop (127.0.0.1). Use it remotely by remote desktop to the laptop. | bridge |
| Only `GVL_HMI` is touched. Writes go only to `Cmd`, `Manual`, `Set`, `Recipe.command/number/edit`, `Test` inputs. `Sts` and `Alarm` are read only. | bridge (`WRITABLE_PREFIXES`) |
| Commands need **Arm** ticked (bar at the bottom left). Arm is off on every page load and turns itself off after 10 min without a command. | bridge and page |
| Abort and alarm Acknowledge always go through, Armed or not. | bridge (`ALWAYS_ALLOWED`) |
| The heartbeat comes from the open page, only while Armed. The PLC ends hand control 5 s after it stops (page closed, frozen, disarmed); recipes and door/vacuum sequences carry on. | page (`plc_link.js`) + PLC |
| `"allow_commands": false` in `bridge_config.json` makes the page view only. | bridge |
| Every write is logged with the time in `bridge_writes.log`. | bridge |
| The PLC's interlocks, modes and permissive masks still decide what moves. The page presses the same buttons as the Weintek panel. | PLC |

The page's user picker (Operator, Engineer...) has no passwords. Anyone at the laptop can reach
every page, so keep the laptop's own login locked.

## Set up (once)

1. Install Python 3.10 or newer, then in this folder: `pip install -r requirements.txt`
2. In CODESYS (commissioning): see `plc/src/hmi_modbus/README.md`. It runs the Modbus server on
   port 502 (done on the bench PLC 2026-12-28).
3. Check `bridge_config.json`: `plc_host` is the PLC (`192.168.50.10`), `plc_port` 502.
   `read_every_s` (0.25) is how often the status and alarm registers are read;
   `read_rest_every_s` (2) is how often the holding registers (what the HMIs wrote) are read back.

## Run

```
python hmi_bridge.py
```

Open http://127.0.0.1:8080 in Chrome or Edge. The bar at the bottom left shows **PLC connected**.
Tick **Arm** to send commands. The window running the bridge shows each write.

Opening `hmi/prototype/index.html` as a file still runs the simulator, as before.

## Test without the PLC

`python test_plc_server.py` starts a pretend PLC (Modbus TCP) on 127.0.0.1:5020. Then run
`python hmi_bridge.py test_config.json` with a file holding `{"plc_host": "127.0.0.1", "plc_port": 5020}`.
It echoes the heartbeat and clears Set ON buttons, nothing more.

## Press every button once (bench, no wiring)

`python button_test.py` (stop the bridge first) presses each HMI button over Modbus, checks the
PLC clears it, and writes what changed to `button_test_report.md`. It switches real outputs, so
only run it while no field wiring is landed.

## Known limits

- The map is GVL_HMI v4. After a GVL_HMI change, rerun `tools/hmi_modbus_map.py` and
  `tools/hmi_modbus_pou.py`, load the new POU, copy the new `modbus_map.json` here, and update
  `js/tags.js` / `js/hmi.js` for new tags.
- REAL word order and STRING byte order were checked on the real PLC (2026-12-28).
- The panel and this bridge both writing at once is not tested yet.
- The alarm history on the Alarms screen starts when the page opens (the PLC keeps no history in GVL_HMI).
