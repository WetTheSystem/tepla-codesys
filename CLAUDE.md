# Working rules for this repo

## Readability comes first (Thomas's rule)

The code must be readable in CODESYS live view by people with little PLC or programming experience.
Code that works but can't be followed online will be refactored, so it is not done.

- Plain-word names with units: `vacuumValveOpen`, `pressure_mbar`. No abbreviations a technician would have to decode.
- Every struct member, enum value and state gets a short comment in plant terms (what it means on the machine), not a restatement of the code.
- Sequences are ST `CASE` on an enum whose state names read like sentences (`WAIT_FOR_BASE_PRESSURE`). Each state does one thing, starts with a one-line comment, and has a visible timeout.
- Every sequence publishes a plain-English `statusText` saying what it is doing or waiting for.
- No pointers, `REFERENCE TO`, interfaces, inheritance, methods or properties. No clever bit tricks beyond the existing permissive masks.
- Short POUs, shallow nesting, one job per POU. Prefer a named member over an array indexed by a code number; arrays are fine for identical items (MFC 1-4) when commented.

## Other rules

- The design doc at https://claude.ai/artifact/HqNpiFarqTmoPnWj8ooirx is the source of truth; update it when a decision changes.
- Keep Thomas's IO layer (doC/diC/aiC/aoC/mfC STRUCT + `*_fxn` ladder FB via VAR_IN_OUT, permissive masks, auto/manual modes). Sequences drive devices through `permissives.0` and `VALUE`.
- New sequencing is ST ENUM + CASE state machines (PackML-lite unit, equipment modules), not SFC.
- `GVL_HMI` is the only symbol set published to the HMI. Changing it means bumping its version constant and noting it in `docs/`.
- Every PLCopenXML change is committed with its regenerated text dumps in `plc/src/`.
- Pressure control supports both MKS T2BA (RS-232 ASCII) and analog; door is an AMCI SD4840E2 stepper over Modbus TCP.
- Do not commit vendor binaries (.ACD, .mer, .project, firmware). Reference them by path on Thomas's laptop: `C:\Users\thefi\OneDrive\Documents\ClassOne`.
