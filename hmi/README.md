# HMI (Weintek cMT3108XH, EasyBuilder Pro)

| File | What it is |
|---|---|
| [`spec/hmi_spec.md`](spec/hmi_spec.md) | Screen specs, navigation, security, tag use, open items. Start here. |
| [`spec/driver_check.md`](spec/driver_check.md) | GVL_HMI checked against the Weintek CODESYS V3 driver limits (generated) |
| [`spec/state_texts.md`](spec/state_texts.md), `.csv` | Text for every enum value, for multi-state objects (generated) |

Regenerate the generated files after a contract change:

```
python3 tools/hmi_tag_table.py docs/GVL_HMI_v2.md plc/src/contract/*.st
python3 tools/hmi_driver_check.py hmi/spec/driver_check.md plc/src/contract/*.st
python3 tools/hmi_state_texts.py hmi/spec/state_texts plc/src/contract/00_enums.st
```

The EBPro project (`.emtp`) will go in `hmi/ebpro/` once it's started from Thomas's demo project.
EBPro project files are kept as source; compiled `.cmtp` downloads are not committed.
