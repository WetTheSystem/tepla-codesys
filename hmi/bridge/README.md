# HMI bridge: the HTML5 HMI on the real PLC

`hmi_bridge.py` lets the HTML5 HMI in `hmi/prototype` run against the real PLC. It runs on the
bench laptop, talks to the PLC's OPC UA server and serves the page at http://127.0.0.1:8080.

```
browser (this laptop only)  <--WebSocket-->  hmi_bridge.py  <--OPC UA-->  PLC GVL_HMI
```

## Safety limits (read this before wiring is connected)

| Limit | Where it is enforced |
|---|---|
| The page opens only on this laptop (127.0.0.1). Use it remotely by remote desktop to the laptop. | bridge |
| Only `GVL_HMI` is touched. Writes go only to `Cmd`, `Manual`, `Set`, `Recipe.command/number/edit`, `Test` inputs. `Sts` and `Alarm` are read only. | bridge (`WRITABLE_PREFIXES`) |
| Commands need **Arm** ticked (bar at the bottom left). Arm is off on every page load and turns itself off after 10 min without a command. | bridge and page |
| Abort, alarm Acknowledge and the heartbeat always go through, Armed or not. | bridge (`ALWAYS_ALLOWED`) |
| `"allow_commands": false` in `bridge_config.json` makes the page view only. | bridge |
| Every write is logged with the time in `bridge_writes.log`. | bridge |
| The PLC's interlocks, modes and permissive masks still decide what moves. The page presses the same buttons as the Weintek panel. | PLC |

The page's user picker (Operator, Engineer...) has no passwords. Anyone at the laptop can reach
every page, so keep the laptop's own login locked.

## Set up (once)

1. Install Python 3.10 or newer, then in this folder: `pip install -r requirements.txt`
2. In CODESYS: Symbol Configuration with `GVL_HMI`, and **Support OPC UA features** ticked, then
   download. The PLC's OPC UA server listens on port 4840.
3. Check `bridge_config.json`: `plc_url` is the PLC (`opc.tcp://192.168.50.10:4840`). If the PLC
   asks for an OPC UA login, put the user in `plc_user` and set the password in the environment
   variable `TEPLA_PLC_PASSWORD` before starting (it is never stored in a file).

## Run

```
python hmi_bridge.py
```

Open http://127.0.0.1:8080 in Chrome or Edge. The bar at the bottom left shows **PLC connected**.
Tick **Arm** to send commands. The window running the bridge shows each write.

Opening `hmi/prototype/index.html` as a file still runs the simulator, as before.

## Test without the PLC

`python test_plc_server.py` starts a pretend PLC on `opc.tcp://127.0.0.1:4840` (needs node, or a
`gvl_hmi.json`). Point `plc_url` at it. It echoes the heartbeat and clears Set ON buttons, nothing more.

## Known limits

- Tags follow `hmi/prototype/js/tags.js` (GVL_HMI v3). If the PLC has newer tags, they are read,
  but the screens don't show them until `tags.js` and `hmi.js` are updated.
- The alarm history on the Alarms screen starts when the page opens (the PLC keeps no history in GVL_HMI).
