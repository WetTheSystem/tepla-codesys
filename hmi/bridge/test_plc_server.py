"""
A pretend PLC for testing the bridge (and the Weintek panel) without the real hardware.

It is a Modbus TCP server with the GVL_HMI register map from modbus_map.json. It does only enough
to show the link works: it echoes the heartbeat, clears Set ON buttons after half a second, and
says which button it got in Sts.statusText.

Start it:  python test_plc_server.py          (listens on 127.0.0.1:5020)
Then set "plc_host": "127.0.0.1", "plc_port": 5020 in bridge_config.json and start hmi_bridge.py.
"""

import asyncio
import pathlib
import struct

from modbus_link import decode, encode, load_map

HOST, PORT = "127.0.0.1", 5020
VERSION, TAGS = load_map(pathlib.Path(__file__).resolve().parent / "modbus_map.json")
registers = {"holding": [0] * 4096, "input": [0] * 4096}


def write_tag(path, value):
    tag = TAGS[path]
    registers[tag["area"]][tag["offset"]:tag["offset"] + tag["size"]] = encode(tag, value)


def read_tag(path):
    tag = TAGS[path]
    return decode(tag, registers[tag["area"]][tag["offset"]:tag["offset"] + tag["size"]])


async def serve_client(reader, writer):
    """Answer function 3, 4 and 16 requests."""
    try:
        while True:
            tid, _proto, length, unit = struct.unpack(">HHHB", await reader.readexactly(7))
            pdu = await reader.readexactly(length - 1)
            function = pdu[0]
            if function in (3, 4):
                start, count = struct.unpack(">HH", pdu[1:5])
                area = registers["holding" if function == 3 else "input"]
                reply = bytes([function, 2 * count]) + struct.pack(f">{count}H", *area[start:start + count])
            elif function == 16:
                start, count = struct.unpack(">HH", pdu[1:5])
                registers["holding"][start:start + count] = struct.unpack(f">{count}H", pdu[6:6 + 2 * count])
                reply = bytes([16]) + struct.pack(">HH", start, count)
            else:
                reply = bytes([function | 0x80, 1])          # illegal function
            writer.write(struct.pack(">HHHB", tid, 0, len(reply) + 1, unit) + reply)
            await writer.drain()
    except (asyncio.IncompleteReadError, ConnectionResetError):
        writer.close()


async def pretend_logic():
    buttons = [p for p, t in TAGS.items() if p.startswith("Cmd.") and t["type"] == "BOOL"]
    write_tag("Sts.interfaceVersion", VERSION)
    write_tag("Sts.pressure_mbar", 1013.0)
    write_tag("Set.gasName[1]", "N2 500")
    write_tag("Set.gasName[2]", "O2 500")
    presses = 0
    while True:
        await asyncio.sleep(0.5)
        write_tag("Sts.heartbeatEcho", read_tag("Cmd.heartbeat"))
        for b in buttons:
            if read_tag(b):
                presses += 1
                write_tag(b, False)                                   # the PLC clears Set ON buttons
                write_tag("Sts.statusText", f"Test PLC: got {b} (press {presses})")


async def main():
    server = await asyncio.start_server(serve_client, HOST, PORT)
    print(f"Test PLC (Modbus TCP) on {HOST}:{PORT}, map version {VERSION}, {len(TAGS)} tags")
    async with server:
        await asyncio.gather(server.serve_forever(), pretend_logic())


if __name__ == "__main__":
    asyncio.run(main())
