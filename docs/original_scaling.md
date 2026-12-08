# Original analog scaling (Rockwell machine)

Read from the FactoryTalk Analog Settings screen photo (`ClassOne\teplapictures\20260813_181422.jpg`)
and drawing 4690 sheet 1. Old counts are 1769-IF8/OF4 counts: 0-5 V = 0-5250, 0-10 V = 0-10500,
4-20 mA = 3200-21000 (note printed on the screen). On "Out" rows the input is the engineering value
and the output is counts.

| Channel | Old module | Raw min | Raw max | Scaled min | Scaled max | Signal (inferred) |
|---|---|---|---|---|---|---|
| MFC 1-3 feedback (O2, N2, Ar 500) | IF8 ch0-2 | 0 | 5250 | 0 | 500 sccm | 0-5 V |
| MFC 4 feedback (CF4 200) | IF8 ch3 | 0 | 5250 | 0 | 200 sccm | 0-5 V |
| MFC 1-3 setpoint | OF4 #1 ch0-2 | 0 | 500 sccm | 0 | 5250 | 0-5 V |
| MFC 4 setpoint | OF4 #1 ch3 | 0 | 200 sccm | 0 | 5250 | 0-5 V |
| Microwave power feedback | IF8 ch4 | 0 | 10500 | 0 | 1000 W | 0-10 V |
| Microwave power setpoint | OF4 #2 | 0 | 1000 W | 0 | 10500 | 0-10 V |
| Chamber pressure | IF8 ch5 | 0 | 10500 | 0 | 10 (mbar) | 0-10 V |
| Chamber temperature | IF8 ch6 | 3400 | 21000 | 0 | 300 C | 4-20 mA (screen shows 3400, not 3200) |
| Endpoint | IF8 ch7 | 0 | 10500 | 0 | 100 (%) | 0-10 V |
| Throttle valve | none | | | | | old machine used the T2BA over RS-232 |

Other screen values: DSC PS Full Scale 9 (code meaning unknown); Settings screen values match the
defaults in `ST_Settings`.

New cards (P2-08AD-2, P2-04AD, P2-08DA-2): the CODESYS device files do not give count ranges.
`DeviceSetup_PRG` assumes 16-bit (0-65535) and must be checked on hardware. The P2-04AD has no
4-20 mA range; the temperature input reads on 0-20 mA, so 4 mA is 20 % of span.
