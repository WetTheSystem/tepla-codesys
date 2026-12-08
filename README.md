# tepla-codesys

Conversion of a Tepla 300 barrel plasma etcher from Rockwell (CompactLogix + PanelView Plus) to an
AutomationDirect ProductivityCODESYS PLC (P2CDS-622) with a Weintek cMT3108XH HMI.

- **Design doc (living source of truth):** https://claude.ai/artifact/HqNpiFarqTmoPnWj8ooirx
- Two workstreams: **Logic** (`plc/`) and **HMI** (`hmi/`). They meet at one contract: `GVL_HMI`.

## Layout

| Path | Contents |
| --- | --- |
| `docs/` | Design notes, IO list, BOM |
| `plc/export/` | PLCopenXML files to import into CODESYS (Project > Import PLCopenXML) |
| `plc/src/` | Text dumps of the PLCopenXML so changes are reviewable in diffs |
| `hmi/` | EasyBuilder Pro project, Weintek tag import, screen specs |
| `reference/` | Notes on the original Logix/FactoryTalk project (binaries stay out of git) |
| `tools/` | Scripts that turn PLCopenXML into readable text |

## Toolchain

- CODESYS V3.5 SP22 Patch 3, device P2CDS-622
- EasyBuilder Pro 6.10, cMT3108XH, CODESYS V3 Ethernet driver

## Workflow

1. Work in CODESYS, then export PLCopenXML to `plc/export/`.
2. Run `python3 tools/plcopen_dump_pous.py plc/export/<file>.xml > plc/src/<name>_pous.txt` (and the types/ladder scripts).
3. Commit the XML together with the text dumps.

`plc/export/Tepla001_baseline.xml` is Thomas's starting project (IO layer: doC/diC/aiC/aoC/mfC
structs + `*_fxn` ladder FBs, vacuum and process SFCs) as of 2026-09-07.
