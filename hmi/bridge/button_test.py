"""Press every HMI button once over Modbus and report what the PLC did.

For bench use only, with NO field wiring landed: the buttons really switch PLC outputs.
Run it on its own (stop hmi_bridge.py first), so only one client writes.

    python button_test.py                 # PLC from bridge_config.json
    python button_test.py test_config.json

For each button it writes 1 to the holding register, then checks that the PLC cleared it
(each press must last one scan) and what changed in the machine state, mode, status text,
last result and alarms. The throttle buttons are left out (no throttle valve on this machine).
Results go to the screen and to button_test_report.md.
"""
import asyncio
import json
import sys
import time
from pathlib import Path

from modbus_link import ModbusClient, decode, encode, load_map

HERE = Path(__file__).parent

# Tests run in this order. ('mode', n) asks for a mode first: 1 Auto, 2 Manual, 3 Maintenance.
DEVICES = ['vacuumValve', 'ventValve', 'microwave', 'pressureControl', 'mfc1', 'mfc2', 'mfc3', 'mfc4']
SEQUENCE = (
    [('mode', 1), 'Cmd.alarmAck', 'Cmd.alarmReset', 'Cmd.reset', 'Cmd.pumpdown', 'Cmd.vent',
     'Cmd.doorClose', 'Cmd.doorOpen', 'Cmd.doorClose', 'Cmd.reset', 'Cmd.start', 'Cmd.hold',
     'Cmd.unhold', 'Cmd.skipStep', 'Cmd.stop', 'Cmd.reset', 'Cmd.start', 'Cmd.stopAndVent',
     'Cmd.abort', 'Cmd.reset', 'Cmd.applySettings', ('mode', 2)]
    + [f'Manual.{d}.{b}' for d in DEVICES for b in ('pbManual', 'pbOn', 'pbOff', 'pbAuto')]
    + [('mode', 3), 'Manual.doorStop', 'Manual.doorResetFault', ('hold', 'Manual.doorJogOpen'),
       ('hold', 'Manual.doorJogClose'), 'Test.start', 'Test.abort', ('mode', 1), 'Cmd.abort',
       'Cmd.reset', 'Cmd.alarmAck', 'Cmd.alarmReset']
)
# What to compare before and after each press
WATCH = ['Sts.unitState', 'Sts.unitMode', 'Sts.lastResult', 'Sts.chamberState', 'Sts.statusText']


class Tester:
    def __init__(self, config):
        _version, self.tags = load_map(HERE / 'modbus_map.json')
        self.client = ModbusClient(config['plc_host'], config['plc_port'], config.get('plc_unit_id', 1))
        self.heartbeat = 0
        self.rows = []

    async def read(self, path):
        t = self.tags[path]
        regs = await self.client.read_registers(3 if t['area'] == 'holding' else 4, t['offset'], t['size'])
        return decode(t, regs)

    async def write(self, path, value):
        t = self.tags[path]
        await self.client.write_registers(t['offset'], encode(t, value))

    async def state(self):
        s = {p: await self.read(p) for p in WATCH}
        words = [await self.read(f'Alarm.active[{w}]') for w in range(8)]
        s['alarms'] = [w * 16 + bit for w in range(8) for bit in range(16) if (words[w] >> bit) & 1]
        return s

    async def beat(self):
        """Keep the HMI heartbeat going, as a real HMI does (no heartbeat = alarm 5)."""
        self.heartbeat = (self.heartbeat + 1) % 32768
        await self.write('Cmd.heartbeat', self.heartbeat)

    async def wait(self, seconds):
        end = time.time() + seconds
        while time.time() < end:
            await self.beat()
            await asyncio.sleep(0.25)

    async def press(self, path):
        before = await self.state()
        await self.write(path, True)
        start, cleared = time.time(), None
        while time.time() - start < 2:
            if not await self.read(path):
                cleared = time.time() - start
                break
            await asyncio.sleep(0.02)
        await self.wait(1.0)
        after = await self.state()
        changes = '; '.join(f'{k.split(".")[-1]} {before[k]!r} -> {after[k]!r}' for k in before if before[k] != after[k])
        result = 'cleared' if cleared is not None else 'NOT CLEARED'
        self.report(path, result, f'{cleared * 1000:.0f} ms' if cleared is not None else '-', changes or 'no change')
        if cleared is None:
            await self.write(path, False)

    async def hold(self, path):
        """Momentary button (door jog): TRUE while held. The PLC must NOT clear it."""
        before = await self.state()
        await self.write(path, True)
        await self.wait(0.5)
        still = await self.read(path)
        await self.write(path, False)
        await self.wait(1.0)
        after = await self.state()
        changes = '; '.join(f'{k.split(".")[-1]} {before[k]!r} -> {after[k]!r}' for k in before if before[k] != after[k])
        self.report(path + ' (hold 0.5 s)', 'held' if still else 'CLEARED WHILE HELD', '-', changes or 'no change')

    async def mode(self, n):
        await self.write('Cmd.modeRequest', n)
        await self.wait(1.0)
        self.report(f'Cmd.modeRequest = {n}', f'mode now {await self.read("Sts.unitMode")}', '-',
                    await self.read('Sts.statusText'))

    def report(self, what, result, time_taken, changes):
        row = (what, result, time_taken, changes)
        self.rows.append(row)
        print(' | '.join(row), flush=True)

    async def run(self):
        await self.client.connect()
        await self.wait(2.0)   # heartbeat up before the first press
        print('version', await self.read('Sts.interfaceVersion'))
        for item in SEQUENCE:
            if isinstance(item, tuple) and item[0] == 'mode':
                await self.mode(item[1])
            elif isinstance(item, tuple) and item[0] == 'hold':
                await self.hold(item[1])
            else:
                await self.press(item)
        await self.client.close()
        with open(HERE / 'button_test_report.md', 'w', encoding='utf-8') as f:
            f.write(f'# Button test {time.strftime("%Y-%m-%d %H:%M")}\n\n| Button | Result | Cleared after | What changed |\n|---|---|---|---|\n')
            for r in self.rows:
                f.write('| ' + ' | '.join(str(x).replace('|', '/') for x in r) + ' |\n')
        bad = [r for r in self.rows if 'NOT' in r[1] or 'WHILE' in r[1]]
        print(f'\n{len(self.rows)} steps, {len(bad)} problems. Report: button_test_report.md')


if __name__ == '__main__':
    cfg_path = Path(sys.argv[1]) if len(sys.argv) > 1 else HERE / 'bridge_config.json'
    asyncio.run(Tester(json.load(open(cfg_path))).run())
