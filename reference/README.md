# Original Rockwell system (reference only)

Files on Thomas's laptop under `ClassOne\` (not committed):

- `Teplabackup20260826.ACD`: CompactLogix program (RSLogix v20). The main sequence is an SFC with ST/ladder actions. Recipes hold 5 steps (mfc1-4_sp, pressure_sp, power_sp, gas/power dwell, epd_delay, level, level_percent). System tests 1-6, AMCI SD4840E2 AOIs, and ASCII commands to the MKS T2BA. Contains many unrelated template tags (cryo, TMA, oven, blower).
- `Tepla_Asher_ASCII_V1.mer`: FactoryTalk View ME runtime. The screens are documented by photos in `ClassOne\teplapictures\`.
- `4690 Tepla 300 upgrade SHT1of2.pdf` / `SHT2of2.pdf`: ClassOne wiring drawings (see the IO table in the design doc).
