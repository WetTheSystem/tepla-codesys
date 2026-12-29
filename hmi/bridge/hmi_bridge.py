"""
Tepla HMI bridge: connects the HTML5 HMI prototype to the real PLC.

What it does, in plain words:
  1. Connects to the PLC's Modbus TCP server. GVL_HMI is laid out in registers by modbus_map.json.
  2. Reads every GVL_HMI tag a few times per second and sends them to the web page.
  3. Writes a tag only when the page asks AND the tag is on the allowed list below
     AND (for anything but Abort and alarm Acknowledge) the page is Armed.
     The heartbeat comes from the open page, never from the bridge, and only while Armed:
     the PLC drops hand control when it stops for 5 s (page closed, frozen or disarmed).
  4. Serves the page itself, on this computer only (127.0.0.1). Other computers can't reach it.

The PLC's own interlocks still decide what really happens. This bridge only presses the same
GVL_HMI buttons the Weintek panel presses.

Start it:   python hmi_bridge.py                (settings in bridge_config.json next to this file)
Then open:  http://127.0.0.1:8080  in Chrome or Edge on this computer.
"""

import asyncio
import datetime
import json
import logging
import pathlib
import re
import sys
import time

from aiohttp import web, WSMsgType
from modbus_link import ModbusClient, decode, encode, load_map

HERE = pathlib.Path(__file__).resolve().parent
PAGE_FOLDER = HERE.parent / "prototype"          # the HTML5 HMI
CONFIG_FILE = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else HERE / "bridge_config.json"   # or give another file
WRITE_LOG = HERE / "bridge_writes.log"           # one line per write sent to the PLC

# Tags the page may write. Everything else (Sts, Alarm, Test results) is read only.
WRITABLE_PREFIXES = (
    "Cmd.", "Manual.", "Set.",
    "Recipe.command", "Recipe.number", "Recipe.edit.",
    "Test.test", "Test.mfc", "Test.setpoint", "Test.start", "Test.abort",
)
# Tags the page may write even when it is not Armed: stopping is always allowed.
ALWAYS_ALLOWED = ("Cmd.abort", "Cmd.alarmAck")   # the heartbeat needs Arm: no Arm = no hand control

ARM_TIMEOUT_S = 600          # Arm switches itself off after 10 minutes without a write

log = logging.getLogger("bridge")


# ---------------------------------------------------------------- settings

def load_config():
    """Read bridge_config.json. Missing keys get safe defaults."""
    config = {
        "plc_host": "192.168.50.10",    # the PLC (Modbus TCP server)
        "plc_port": 502,
        "plc_unit_id": 1,
        "listen_port": 8080,
        "read_every_s": 0.25,
        "read_rest_every_s": 2.0,
        "allow_commands": True,         # False = the page can only look, never write
    }
    if CONFIG_FILE.exists():
        config.update(json.loads(CONFIG_FILE.read_text()))
    return config


# ---------------------------------------------------------------- tag paths

def path_to_keys(path):
    """'Recipe.edit.steps[2].powerSp_W' -> ['Recipe', 'edit', 'steps', 2, 'powerSp_W']"""
    keys = []
    for part in path.split("."):
        match = re.fullmatch(r"(\w+)((?:\[\d+\])*)", part)
        keys.append(match.group(1))
        keys += [int(n) for n in re.findall(r"\[(\d+)\]", match.group(2))]
    return keys


def put(tree, keys, value):
    """Put value into a nested dict/list tree at keys, making lists and dicts as needed."""
    for i, key in enumerate(keys):
        last = i == len(keys) - 1
        if isinstance(key, int):
            while len(tree) <= key:
                tree.append(None)
            if last:
                tree[key] = value
            else:
                if tree[key] is None:
                    tree[key] = [] if isinstance(keys[i + 1], int) else {}
                tree = tree[key]
        else:
            if last:
                tree[key] = value
            else:
                tree = tree.setdefault(key, [] if isinstance(keys[i + 1], int) else {})


# ---------------------------------------------------------------- the PLC side

class Plc:
    """The Modbus TCP link to GVL_HMI on the PLC (register map: modbus_map.json)."""

    def __init__(self, config):
        self.config = config
        self.version, self.tags = load_map(HERE / "modbus_map.json")   # 'Sts.pressure_mbar' -> area, offset, size, type
        self.client = None
        self.snapshot = {}      # latest values, nested like GVL_HMI
        self.regs = None        # latest register copies: {'holding': [...], 'input': [...]}
        self.rest_read_at = 0   # time of the last full read
        self.connected = False
        self.last_error = ""
        # How far each area goes, so one read covers all of it
        self.area_size = {area: max(t["offset"] + t["size"] for t in self.tags.values() if t["area"] == area)
                          for area in ("holding", "input")}

    async def connect(self):
        self.client = ModbusClient(self.config["plc_host"], self.config["plc_port"], self.config["plc_unit_id"])
        await self.client.connect()
        self.connected = True
        self.last_error = ""
        log.info("Connected to %s:%d, %d GVL_HMI tags (map version %d)", self.config["plc_host"],
                 self.config["plc_port"], len(self.tags), self.version)

    async def read_all(self):
        """Read the registers and rebuild the snapshot.

        Each request of 120 registers takes about 20 ms on this PLC. Everything the PLC writes
        (input registers) is read every time. The holding registers (what the HMIs wrote, and
        what the PLC copied back into them) only change on a write, so they are read every
        read_rest_every_s; a write from this bridge updates the copy straight away.
        """
        if self.regs is None or time.time() - self.rest_read_at >= self.config["read_rest_every_s"]:
            self.regs = {"holding": await self.client.read_registers(3, 0, self.area_size["holding"]),
                         "input": await self.client.read_registers(4, 0, self.area_size["input"])}
            self.rest_read_at = time.time()
        else:
            self.regs["input"] = await self.client.read_registers(4, 0, self.area_size["input"])
        snapshot = {}
        for path, tag in self.tags.items():
            value = decode(tag, self.regs[tag["area"]][tag["offset"]:tag["offset"] + tag["size"]])
            put(snapshot, path_to_keys(path), value)
        self.snapshot = snapshot

    async def write(self, path, value):
        """Write one GVL_HMI tag. Only holding registers can be written."""
        tag = self.tags.get(path)
        if tag is None:
            raise KeyError(f"{path} is not in the register map")
        if tag["area"] != "holding":
            raise PermissionError(f"{path} is an input register (PLC only)")
        words = encode(tag, value)
        await self.client.write_registers(tag["offset"], words)
        if self.regs:   # show the new value at once instead of after the next full read
            self.regs["holding"][tag["offset"]:tag["offset"] + len(words)] = words

    async def close(self):
        self.regs = None
        if self.client:
            await self.client.close()
        self.connected = False


# ---------------------------------------------------------------- the web page side

class Bridge:
    def __init__(self, config):
        self.config = config
        self.plc = Plc(config)
        self.pages = set()       # open web pages (WebSockets)
        self.armed_until = {}    # web page -> time when its Arm runs out

    def allowed(self, page, path):
        """Return '' if the write may go to the PLC, otherwise the reason it may not."""
        if not self.config["allow_commands"]:
            return "Commands are switched off in bridge_config.json"
        if not path.startswith(WRITABLE_PREFIXES):
            return f"{path} is read only"
        if path.startswith(ALWAYS_ALLOWED):
            return ""
        if time.time() > self.armed_until.get(page, 0):
            return "Tick Arm first"
        return ""

    async def plc_loop(self):
        """Keep the PLC link up and send fresh values to every page."""
        while True:
            try:
                if not self.plc.connected:
                    await self.plc.connect()
                await self.plc.read_all()
                await self.send_all({"type": "values", "values": self.plc.snapshot})
                await asyncio.sleep(self.config["read_every_s"])
            except Exception as error:
                self.plc.last_error = str(error) or type(error).__name__
                log.warning("PLC link problem: %s (retrying in 3 s)", self.plc.last_error)
                await self.plc.close()
                await self.send_all(self.status_message())
                await asyncio.sleep(3)

    def status_message(self, page=None):
        armed_left = max(0, int(self.armed_until.get(page, 0) - time.time())) if page else 0
        return {"type": "status", "plcConnected": self.plc.connected, "plcError": self.plc.last_error,
                "plcUrl": f"{self.config['plc_host']}:{self.config['plc_port']}", "commandsAllowed": self.config["allow_commands"],
                "armedSecondsLeft": armed_left}

    async def send_all(self, message):
        text = json.dumps(message)
        for page in list(self.pages):
            try:
                await page.send_str(text)
            except Exception:
                self.pages.discard(page)

    async def handle_page(self, request):
        page = web.WebSocketResponse(heartbeat=10)
        await page.prepare(request)
        self.pages.add(page)
        await page.send_str(json.dumps(self.status_message(page)))
        try:
            async for message in page:
                if message.type != WSMsgType.TEXT:
                    continue
                request_ = json.loads(message.data)
                if request_.get("type") == "arm":
                    self.armed_until[page] = time.time() + ARM_TIMEOUT_S if request_.get("on") else 0
                    log.info("Arm %s", "ON" if request_.get("on") else "OFF")
                elif request_.get("type") == "write":
                    await self.handle_write(page, request_["path"], request_["value"])
                await page.send_str(json.dumps(self.status_message(page)))
        finally:
            self.pages.discard(page)
            self.armed_until.pop(page, None)
        return page

    async def handle_write(self, page, path, value):
        reason = self.allowed(page, path)
        if not reason and not self.plc.connected:
            reason = "PLC not connected"
        if reason:
            if path != "Cmd.heartbeat":
                await page.send_str(json.dumps({"type": "refused", "path": path, "reason": reason}))
            return
        try:
            await self.plc.write(path, value)
            if path != "Cmd.heartbeat":
                if self.armed_until.get(page, 0) > time.time():      # each write restarts the Arm timer
                    self.armed_until[page] = time.time() + ARM_TIMEOUT_S
                with WRITE_LOG.open("a") as f:
                    f.write(f"{datetime.datetime.now():%Y-%m-%d %H:%M:%S}  {path} = {json.dumps(value)}\n")
                log.info("Wrote %s = %s", path, value)
        except Exception as error:
            await page.send_str(json.dumps({"type": "refused", "path": path, "reason": str(error)}))

    async def handle_index(self, request):
        raise web.HTTPFound("/index.html?live=1")


async def main():
    logging.basicConfig(level=logging.INFO, format="%(asctime)s  %(message)s", datefmt="%H:%M:%S")
    config = load_config()
    bridge = Bridge(config)
    app = web.Application()
    app.router.add_get("/", bridge.handle_index)
    app.router.add_get("/ws", bridge.handle_page)
    app.router.add_static("/", PAGE_FOLDER)
    runner = web.AppRunner(app)
    await runner.setup()
    # 127.0.0.1 only: the page can't be opened from any other computer.
    await web.TCPSite(runner, "127.0.0.1", config["listen_port"]).start()
    log.info("HMI page: http://127.0.0.1:%d   PLC: %s   commands %s", config["listen_port"],
             f"{config['plc_host']}:{config['plc_port']}", "allowed (Arm needed)" if config["allow_commands"] else "OFF")
    await bridge.plc_loop()


if __name__ == "__main__":
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        sys.exit(0)
