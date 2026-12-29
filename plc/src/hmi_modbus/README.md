# HMI link over Modbus TCP

The P2CDS-622 can't publish tags by name, so the Weintek panel and the browser HMI reach
`GVL_HMI` through numbered Modbus registers. The PLC is the Modbus TCP server on port 502.

- Register map: [`docs/hmi_modbus_map.md`](../../../docs/hmi_modbus_map.md)
- PLC code: `hmi_modbus.st` (source) and `plc/export/hmi_modbus.xml` (to import)
- Both are generated. After a GVL_HMI change run, from the repo root:

```
python3 tools/hmi_modbus_map.py docs/hmi_modbus_map.md hmi/bridge/modbus_map.json plc/src/contract/00_enums.st plc/src/contract/10_structs.st plc/src/contract/20_gvls.st
python3 tools/hmi_modbus_pou.py hmi/bridge/modbus_map.json plc/src/contract/00_enums.st plc/src/hmi_modbus/hmi_modbus.st
python3 tools/st2plcopen.py plc/export/hmi_modbus.xml hmi_modbus plc/src/hmi_modbus/hmi_modbus.st
```

## Putting it in a CODESYS project

1. Library Manager: add **ModbusFB** (4.5.0.0 on the bench PLC).
2. Project > Import PLCopenXML > `plc/export/hmi_modbus.xml`.
3. **By hand:** CODESYS won't import a UNION, so add the DUT `U_TwoRegisters` yourself
   (Add Object > DUT > Union) and paste its four members from the top of `hmi_modbus.st`.
4. Main task, in this order: `HmiModbusIn_PRG`, `HmiInput_PRG`, ... logic ...,
   `HmiOutput_PRG`, `HmiModbusOut_PRG`. All in the same task.
5. Build. Port 502 opens once the program runs (`GVL_Modbus.statusText` says what it is doing).

Bench result 2026-12-28 on the real PLC: 0 build errors, 394 tags matched, 231 setpoints
written and read back, 200 of 200 fast button presses each seen once.

## For technicians: changing a value from CODESYS live view

Values the HMI writes (`GVL_HMI.Cmd`, `Manual`, `Set`, `Recipe.edit`, `Recipe.command`,
`Recipe.number`, `Test` inputs) are copied from the holding registers every scan, so
**writing them in `GVL_HMI` does not stick**. Write the holding register instead:
`GVL_Modbus.holding[N]`, where N is in the comment on that tag's line in
`CopyHoldingToHmi_PRG` (for example `GVL_HMI.Cmd.reset` is `4x-5`, so N = 4).
REAL values take two registers, so for those use the HMI or the browser page instead.

Values only the PLC writes (`GVL_HMI.Sts`, `Alarm`, results) can be watched in `GVL_HMI` as usual.

## Limits

- One writing client at a time (the panel or the browser bridge, not both) until tested.
- Modbus has no login: keep the PLC network (192.168.50.x) separate, and keep the browser
  bridge on localhost.
- The four throttle buttons (`Manual.throttle*`) do nothing on this machine and are left off
  the screens.
