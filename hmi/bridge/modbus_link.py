"""
The Modbus TCP link to GVL_HMI on the PLC, using the register map in modbus_map.json
(made by tools/hmi_modbus_map.py from the PLC contract, the same map the Weintek panel uses).

Only three Modbus functions are used, so this is written out by hand instead of pulling in a library:
  3  = read holding registers  (tags the HMI writes: Cmd, Manual, Set, Recipe edit, Test inputs)
  4  = read input registers    (tags the PLC writes: Sts, Alarm, results)
  16 = write holding registers

Encoding (must match the PLC's copy POU, check on the bench with one REAL and one STRING):
  BOOL: 0 or 1. INT, enum: signed 16 bit. UINT, WORD: unsigned 16 bit.
  REAL, DINT: 2 registers, low word first. STRING(n): n/2 registers, first character in the low byte.
"""

import asyncio
import json
import pathlib
import struct

MAX_PER_READ = 120               # Modbus allows 125 registers per read; stay a little under


class ModbusError(Exception):
    pass


class ModbusClient:
    """A minimal Modbus TCP client: one request at a time."""

    def __init__(self, host, port=502, unit_id=1, timeout_s=3):
        self.host, self.port, self.unit_id, self.timeout_s = host, port, unit_id, timeout_s
        self.reader = self.writer = None
        self.transaction = 0
        self.lock = asyncio.Lock()

    async def connect(self):
        self.reader, self.writer = await asyncio.wait_for(
            asyncio.open_connection(self.host, self.port), self.timeout_s)

    async def close(self):
        if self.writer:
            self.writer.close()
            try:
                await self.writer.wait_closed()
            except Exception:
                pass
        self.reader = self.writer = None

    async def request(self, function, body):
        """Send one request (function code + body) and return the reply body."""
        async with self.lock:
            self.transaction = (self.transaction + 1) % 65536
            pdu = bytes([function]) + body
            header = struct.pack(">HHHB", self.transaction, 0, len(pdu) + 1, self.unit_id)
            self.writer.write(header + pdu)
            await self.writer.drain()
            reply_header = await asyncio.wait_for(self.reader.readexactly(7), self.timeout_s)
            _tid, _proto, length, _unit = struct.unpack(">HHHB", reply_header)
            reply = await asyncio.wait_for(self.reader.readexactly(length - 1), self.timeout_s)
            if reply[0] == function | 0x80:
                raise ModbusError(f"PLC refused function {function}: exception code {reply[1]}")
            return reply[1:]

    async def read_registers(self, function, start, count):
        """Read count registers (function 3 = holding, 4 = input), in pieces the PLC accepts."""
        values = []
        while count > 0:
            n = min(count, MAX_PER_READ)
            reply = await self.request(function, struct.pack(">HH", start, n))
            values += list(struct.unpack(f">{n}H", reply[1:1 + 2 * n]))
            start, count = start + n, count - n
        return values

    async def write_registers(self, start, values):
        body = struct.pack(">HHB", start, len(values), 2 * len(values)) + struct.pack(f">{len(values)}H", *values)
        await self.request(16, body)


# ---------------------------------------------------------------- tag <-> registers

def decode(tag, regs):
    """Registers -> the tag's value."""
    kind = tag["type"]
    if kind == "BOOL":
        return regs[0] != 0
    if kind in ("INT", "INT (enum)", "SINT"):
        return struct.unpack("<h", struct.pack("<H", regs[0]))[0]
    if kind in ("UINT", "WORD", "USINT", "BYTE"):
        return regs[0]
    raw = b"".join(struct.pack("<H", r) for r in regs)          # low word first, low byte first
    if kind == "REAL":
        return round(struct.unpack("<f", raw)[0], 6)
    if kind in ("DINT", "TIME"):
        return struct.unpack("<i", raw)[0]
    if kind in ("UDINT", "DWORD"):
        return struct.unpack("<I", raw)[0]
    if kind.startswith("STRING"):
        return raw.split(b"\0", 1)[0].decode("latin-1")
    raise ValueError(f"Unknown type {kind} for {tag['path']}")


def encode(tag, value):
    """The tag's value -> registers."""
    kind = tag["type"]
    if kind == "BOOL":
        return [1 if value else 0]
    if kind in ("INT", "INT (enum)", "SINT"):
        return [struct.unpack("<H", struct.pack("<h", int(value)))[0]]
    if kind in ("UINT", "WORD", "USINT", "BYTE"):
        return [int(value) & 0xFFFF]
    if kind == "REAL":
        raw = struct.pack("<f", float(value))
    elif kind in ("DINT", "TIME"):
        raw = struct.pack("<i", int(value))
    elif kind in ("UDINT", "DWORD"):
        raw = struct.pack("<I", int(value))
    elif kind.startswith("STRING"):
        raw = str(value).encode("latin-1", "replace")[:2 * tag["size"]].ljust(2 * tag["size"], b"\0")
    else:
        raise ValueError(f"Unknown type {kind} for {tag['path']}")
    return list(struct.unpack(f"<{len(raw) // 2}H", raw))


def load_map(path):
    data = json.loads(pathlib.Path(path).read_text())
    return data["interfaceVersion"], {t["path"]: t for t in data["tags"]}
