"""
A pretend PLC for testing the bridge without the real hardware.

It is an OPC UA server laid out like the CODESYS one (Objects > DeviceSet > ... > GVL_HMI) with the
GVL_HMI tags from hmi/prototype/js/tags.js. It does only enough to show the link works:
it echoes the heartbeat, clears Set ON buttons after half a second, and counts them in Sts.statusText.

Start it:  python test_plc_server.py          (listens on opc.tcp://127.0.0.1:4840)
Then set "plc_url": "opc.tcp://127.0.0.1:4840" in bridge_config.json and start hmi_bridge.py.
Needs node (to read tags.js) or a gvl_hmi.json next to this file.
"""

import asyncio
import json
import pathlib
import subprocess

from asyncua import Server, ua

HERE = pathlib.Path(__file__).resolve().parent
TAGS_JS = HERE.parent / "prototype" / "js" / "tags.js"


def load_gvl_hmi():
    """GVL_HMI as nested dicts, from tags.js (via node) or from gvl_hmi.json."""
    json_file = HERE / "gvl_hmi.json"
    if json_file.exists():
        return json.loads(json_file.read_text())
    script = f"eval(require('fs').readFileSync({json.dumps(str(TAGS_JS))},'utf8') + ';console.log(JSON.stringify(GVL_HMI))');"
    return json.loads(subprocess.run(["node", "-e", script], capture_output=True, text=True, check=True).stdout)


def variant_type(name, value):
    """Pick a PLC-like data type from the tag name and its starting value."""
    if isinstance(value, bool):
        return ua.VariantType.Boolean
    if isinstance(value, str):
        return ua.VariantType.String
    if isinstance(value, float) or "_" in name:      # unit suffix (_mbar, _s, _W) = REAL
        return ua.VariantType.Float
    return ua.VariantType.Int32


async def add_tags(parent, ns, name, value, path, nodes):
    """Structs and arrays of structs become variables with children, like CODESYS shows them."""
    if isinstance(value, dict):
        node = await parent.add_variable(ns, name, 0)
        for key, sub in value.items():
            await add_tags(node, ns, key, sub, f"{path}.{key}", nodes)
    elif isinstance(value, list) and value and isinstance(value[0], dict):
        node = await parent.add_variable(ns, name, 0)
        for i, sub in enumerate(value):
            await add_tags(node, ns, f"[{i}]", sub, f"{path}[{i}]", nodes)
    else:
        vtype = variant_type(name, value[0] if isinstance(value, list) and value else value)
        if isinstance(value, list):
            value = [float(v) if vtype == ua.VariantType.Float else v for v in value]
        elif vtype == ua.VariantType.Float:
            value = float(value)
        node = await parent.add_variable(ns, name, value, varianttype=vtype)
        await node.set_writable()
        nodes[path.lstrip(".")] = node


async def main():
    server = Server()
    await server.init()
    server.set_endpoint("opc.tcp://127.0.0.1:4840")
    ns = await server.register_namespace("test-plc")
    parent = server.nodes.objects
    for folder in ("DeviceSet", "TestPLC", "Resources", "Application", "GlobalVars"):
        parent = await parent.add_folder(ns, folder)
    nodes = {}
    gvl = await parent.add_object(ns, "GVL_HMI")
    for key, value in load_gvl_hmi().items():
        await add_tags(gvl, ns, key, value, key, nodes)
    print(f"Test PLC up on opc.tcp://127.0.0.1:4840 with {len(nodes)} tags")

    buttons = ["start", "stop", "abort", "reset", "hold", "unhold", "skipStep", "pumpdown", "vent",
               "doorOpen", "doorClose", "alarmAck", "alarmReset", "applySettings", "stopAndVent"]
    presses = 0
    async with server:
        while True:
            await asyncio.sleep(0.5)
            await nodes["Sts.heartbeatEcho"].write_value(
                await nodes["Cmd.heartbeat"].read_value(), ua.VariantType.Int32)
            for b in buttons:
                if await nodes[f"Cmd.{b}"].read_value():
                    presses += 1
                    await nodes[f"Cmd.{b}"].write_value(False)          # the PLC clears Set ON buttons
                    await nodes["Sts.statusText"].write_value(f"Test PLC: got Cmd.{b} (press {presses})")


if __name__ == "__main__":
    asyncio.run(main())
