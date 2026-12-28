"""
Tepla HMI bridge: connects the HTML5 HMI prototype to the real PLC.

What it does, in plain words:
  1. Logs in to the PLC's OPC UA server and finds the GVL_HMI tags (nothing else).
  2. Reads every GVL_HMI tag a few times per second and sends them to the web page.
  3. Writes a tag only when the page asks AND the tag is on the allowed list below
     AND (for anything but Abort, alarm Acknowledge and the heartbeat) the page is Armed.
  4. Serves the page itself, on this computer only (127.0.0.1). Other computers can't reach it.

The PLC's own interlocks still decide what really happens. This bridge only presses the same
GVL_HMI buttons the Weintek panel presses.

Start it:   python hmi_bridge.py                (settings in bridge_config.json next to this file)
Then open:  http://127.0.0.1:8080  in Chrome or Edge on this computer.
"""

import asyncio
import os
import datetime
import json
import logging
import pathlib
import re
import sys
import time

from aiohttp import web, WSMsgType
from asyncua import Client, ua

HERE = pathlib.Path(__file__).resolve().parent
PAGE_FOLDER = HERE.parent / "prototype"          # the HTML5 HMI
CONFIG_FILE = HERE / "bridge_config.json"
WRITE_LOG = HERE / "bridge_writes.log"           # one line per write sent to the PLC

# Tags the page may write. Everything else (Sts, Alarm, Test results) is read only.
WRITABLE_PREFIXES = (
    "Cmd.", "Manual.", "Set.",
    "Recipe.command", "Recipe.number", "Recipe.edit.",
    "Test.test", "Test.mfc", "Test.setpoint", "Test.start", "Test.abort",
)
# Tags the page may write even when it is not Armed: stopping is always allowed.
ALWAYS_ALLOWED = ("Cmd.abort", "Cmd.alarmAck", "Cmd.heartbeat")

ARM_TIMEOUT_S = 600          # Arm switches itself off after 10 minutes without a write

log = logging.getLogger("bridge")


# ---------------------------------------------------------------- settings

def load_config():
    """Read bridge_config.json. Missing keys get safe defaults."""
    config = {
        "plc_url": "opc.tcp://192.168.50.10:4840",
        "plc_user": "",                 # leave empty if the PLC needs no OPC UA login
        "plc_password_env": "TEPLA_PLC_PASSWORD",   # password is read from this environment variable
        "listen_port": 8080,
        "read_every_s": 0.25,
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


def json_value(value):
    """Turn an OPC UA value into something JSON can carry."""
    if isinstance(value, (list, tuple)):
        return [json_value(v) for v in value]
    if isinstance(value, (bool, int, float, str)) or value is None:
        return value
    if isinstance(value, datetime.datetime):
        return value.isoformat()
    return str(value)


# ---------------------------------------------------------------- the PLC side

class Plc:
    """The OPC UA link to GVL_HMI on the PLC."""

    def __init__(self, config):
        self.config = config
        self.client = None
        self.tags = {}          # 'Sts.pressure_mbar' -> {'node': Node, 'type': VariantType}
        self.snapshot = {}      # latest values, nested like GVL_HMI
        self.connected = False
        self.last_error = ""

    async def connect(self):

        self.client = Client(self.config["plc_url"], timeout=4)
        if self.config["plc_user"]:
            self.client.set_user(self.config["plc_user"])
            self.client.set_password(os.environ.get(self.config["plc_password_env"], ""))
        await self.client.connect()
        gvl = await self.find_gvl_hmi()
        self.tags = {}
        await self.collect_tags(gvl, "")
        self.connected = True
        self.last_error = ""
        log.info("Connected to %s, found %d GVL_HMI tags", self.config["plc_url"], len(self.tags))

    async def find_gvl_hmi(self):
        """Look through the PLC's address space (breadth first) for the node called GVL_HMI."""
        queue = [(self.client.nodes.objects, 0)]
        while queue:
            node, depth = queue.pop(0)
            for child in await node.get_children(refs=ua.NodeIds.HierarchicalReferences):
                name = (await child.read_browse_name()).Name
                if name == "GVL_HMI":
                    return child
                if depth < 8:
                    queue.append((child, depth + 1))
        raise RuntimeError("GVL_HMI not found. Is it in the Symbol Configuration with OPC UA on?")

    async def collect_tags(self, node, prefix):
        """Walk GVL_HMI: structs have child variables, plain values and arrays of plain values don't."""
        for child in await node.get_children(refs=ua.NodeIds.HierarchicalReferences):
            if await child.read_node_class() != ua.NodeClass.Variable:
                continue
            name = (await child.read_browse_name()).Name
            # Array elements of structs are named like 'steps[2]'; keep that, join others with '.'
            path = f"{prefix}{name}" if name.startswith("[") or not prefix else f"{prefix}.{name}"
            grandchildren = [g for g in await child.get_children(refs=ua.NodeIds.HierarchicalReferences)
                             if await g.read_node_class() == ua.NodeClass.Variable]
            if grandchildren:
                await self.collect_tags(child, path)
            else:
                self.tags[path] = {"node": child, "type": await child.read_data_type_as_variant_type()}

    async def read_all(self):
        """Read every GVL_HMI tag in one request and rebuild the snapshot."""
        paths = list(self.tags)
        values = await self.client.read_values([self.tags[p]["node"] for p in paths])
        snapshot = {}
        for path, value in zip(paths, values):
            put(snapshot, path_to_keys(path), json_value(value))
        self.snapshot = snapshot

    async def write(self, path, value):
        """Write one GVL_HMI tag, using the PLC's own data type for it."""
        tag = self.tags.get(path)
        if tag is None:
            # A single element of a plain array, e.g. 'Manual.mfcSp_sccm[2]': rewrite the whole array.
            match = re.fullmatch(r"(.+)\[(\d+)\]", path)
            if not match or match.group(1) not in self.tags:
                raise KeyError(f"No such tag on the PLC: {path}")
            tag = self.tags[match.group(1)]
            array = list(await tag["node"].read_value())
            array[int(match.group(2))] = value
            value = array
        if tag["type"] in (ua.VariantType.Float, ua.VariantType.Double):
            value = [float(v) for v in value] if isinstance(value, list) else float(value)
        elif tag["type"] not in (ua.VariantType.Boolean, ua.VariantType.String):
            value = [int(v) for v in value] if isinstance(value, list) else int(value)
        await tag["node"].write_value(value, tag["type"])

    async def close(self):
        if self.client:
            try:
                await self.client.disconnect()
            except Exception:
                pass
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
                "plcUrl": self.config["plc_url"], "commandsAllowed": self.config["allow_commands"],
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
    logging.getLogger("asyncua").setLevel(logging.ERROR)     # keep the window readable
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
             config["plc_url"], "allowed (Arm needed)" if config["allow_commands"] else "OFF")
    await bridge.plc_loop()


if __name__ == "__main__":
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        sys.exit(0)
