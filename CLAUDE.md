# Working rules for this repo

- The design doc at https://claude.ai/artifact/HqNpiFarqTmoPnWj8ooirx is the source of truth; update it when a decision changes.
- Keep Thomas's IO layer (doC/diC/aiC/aoC/mfC STRUCT + `*_fxn` ladder FB via VAR_IN_OUT, permissive masks, auto/manual modes). Sequences drive devices through `permissives.0` and `VALUE`.
- New sequencing is ST ENUM + CASE state machines (PackML-lite unit, equipment modules), not SFC.
- `GVL_HMI` is the only symbol set published to the HMI. Changing it means bumping its version constant and noting it in `docs/`.
- Every PLCopenXML change is committed with its regenerated text dumps in `plc/src/`.
- Pressure control supports both MKS T2BA (RS-232 ASCII) and analog; door is an AMCI SD4840E2 stepper over Modbus TCP.
- Do not commit vendor binaries (.ACD, .mer, .project, firmware). Reference them by path on Thomas's laptop: `C:\Users\thefi\OneDrive\Documents\ClassOne`.
