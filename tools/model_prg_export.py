#!/usr/bin/env python3
"""Build plc/export/io_model.xml: changes to Thomas's IO layer (model type, model_PRG, scaling_fxn).

The `model` type and the fixed scaling_fxn come from plc/src/io/*.st. model_PRG is copied rung for rung from the
baseline export, and one new rung is added per entry in NEW_RUNGS below, drawn exactly like his
existing rungs: [present] contact -> diC_fxn/doC_fxn -> input bit / output coil.

Every object keeps the ObjectId and folder it has in the baseline, so CODESYS import offers to
replace Thomas's objects instead of adding copies.

Usage: python3 tools/model_prg_export.py plc/export/Tepla001_baseline.xml plc/export/io_model.xml plc/src/io/*.st
"""
import re
import sys
from xml.sax.saxutils import escape

sys.path.insert(0, __file__.rsplit('/', 1)[0])
import st2plcopen as s2p  # noqa: E402

# (model member, kind, IO bit, rung comment). Addresses are placeholders until wiring is confirmed.
NEW_RUNGS = [
    ('door_open_switch', 'di', 'GVL.local_di01_byte1.2', 'Door open switch'),
    ('door_drive_error', 'di', 'GVL.local_di01_byte1.3', 'Door drive error signal from the AMCI drive'),
    ('microwave_alarm', 'di', 'GVL.local_di01_byte1.4', 'Microwave generator alarm contact'),
    ('safety_relay_ok', 'di', 'GVL.local_di01_byte1.5', 'Safety relay healthy (E-stop and interlocks)'),
    ('light_green', 'do', 'GVL.local_do01_byte1.5', 'Light tower green'),
    ('light_amber', 'do', 'GVL.local_do01_byte1.6', 'Light tower amber'),
    ('light_red', 'do', 'GVL.local_do01_byte1.7', 'Light tower red'),
    ('horn', 'do', 'GVL.local_do01_byte2.0', 'Alarm horn'),
]

TITLE = '''            <comment localId="{c}" height="0" width="0">
              <position x="0" y="0" />
              <content>
                <xhtml xmlns="http://www.w3.org/1999/xhtml">{text}</xhtml>
              </content>
            </comment>
            <vendorElement localId="{t}">
              <position x="0" y="0" />
              <alternativeText>
                <xhtml xmlns="http://www.w3.org/1999/xhtml" />
              </alternativeText>
              <addData>
                <data name="http://www.3s-software.com/plcopenxml/fbdelementtype" handleUnknown="implementation">
                  <ElementType xmlns="">networktitle</ElementType>
                </data>
              </addData>
            </vendorElement>
            <contact localId="{k}">
              <position x="0" y="0" />
              <connectionPointIn>
                <connection refLocalId="0" />
              </connectionPointIn>
              <connectionPointOut />
              <variable>GVL.model.{m}.present</variable>
            </contact>
            <inVariable localId="{v}">
              <position x="0" y="0" />
              <connectionPointOut />
              <expression>GVL.model.{m}</expression>
            </inVariable>
'''
CALL_TYPE = '''              <addData>
                <data name="http://www.3s-software.com/plcopenxml/fbdcalltype" handleUnknown="implementation">
                  <CallType xmlns="">functionblock</CallType>
                </data>
              </addData>
            </block>
'''


def di_rung(ids, m, bit, text):
    c, t, k, b, v, i = ids
    return (TITLE.format(c=c, t=t, k=k, v=v, m=m, text=escape(text)) + f'''            <inVariable localId="{i}">
              <position x="0" y="0" />
              <connectionPointOut />
              <expression>{bit}</expression>
            </inVariable>
            <block localId="{b}" typeName="diC_fxn" instanceName="{m}_fxn">
              <position x="0" y="0" />
              <inputVariables>
                <variable formalParameter="EN">
                  <connectionPointIn>
                    <connection refLocalId="{k}" />
                  </connectionPointIn>
                </variable>
                <variable formalParameter="dic">
                  <connectionPointIn>
                    <connection refLocalId="{v}" />
                  </connectionPointIn>
                </variable>
                <variable formalParameter="in">
                  <connectionPointIn>
                    <connection refLocalId="{i}" />
                  </connectionPointIn>
                </variable>
              </inputVariables>
              <inOutVariables />
              <outputVariables />
''' + CALL_TYPE)


def do_rung(ids, m, bit, text):
    c, t, k, b, v, o = ids
    return (TITLE.format(c=c, t=t, k=k, v=v, m=m, text=escape(text)) + f'''            <block localId="{b}" typeName="doC_fxn" instanceName="{m}_fxn">
              <position x="0" y="0" />
              <inputVariables>
                <variable formalParameter="EN">
                  <connectionPointIn>
                    <connection refLocalId="{k}" />
                  </connectionPointIn>
                </variable>
                <variable formalParameter="doc">
                  <connectionPointIn>
                    <connection refLocalId="{v}" />
                  </connectionPointIn>
                </variable>
              </inputVariables>
              <inOutVariables />
              <outputVariables>
                <variable formalParameter="out">
                  <connectionPointOut />
                </variable>
              </outputVariables>
''' + CALL_TYPE + f'''            <coil localId="{o}">
              <position x="0" y="0" />
              <connectionPointIn>
                <connection refLocalId="{b}" formalParameter="out" />
              </connectionPointIn>
              <connectionPointOut />
              <variable>{bit}</variable>
            </coil>
''')


def keep_folders(struct, names):
    """Cut the baseline project tree down to the folders that hold `names`."""
    out, stack = [], []
    for line in struct.splitlines(keepends=True):
        o = re.search(r'<Object Name="(\w+)"', line)
        if '<Folder ' in line:
            stack.append([line, False])
        elif '</Folder>' in line:
            opened, used = stack.pop()
            if used:
                out.append(line)
        elif o and o.group(1) in names and line.rstrip().endswith('/>'):
            for item in stack:
                if not item[1]:
                    out.append(item[0])
                    item[1] = True
            out.append(line)
    return '\n' + ''.join(out) + '      '


def strip_out_cpo(pou):
    """CODESYS exports an empty connectionPointOut in outVariable, but its importer rejects it."""
    return re.sub(r'(<outVariable [^>]*>(?:(?!</outVariable>).)*?</connectionPointIn>\s*)<connectionPointOut />\s*',
                  r'\1', pou, flags=re.S)


ENO_ONLY = ('<outputVariables>\n                <variable formalParameter="ENO">\n'
            '                  <connectionPointOut />\n                </variable>\n'
            '              </outputVariables>')


def add_eno(pou):
    """A box with EN but no output pin ends the rung, and CODESYS then never calls it (found in the
    soft-PLC simulation: every diC_fxn/aiC_fxn box in model_PRG and mfC_fxn's mfc_feedback box never ran).
    Giving the box its ENO pin, as Ladder > EN/ENO > ENO does in the editor, makes it run."""
    return pou.replace('<outputVariables />', ENO_ONLY)


def patch_aic_fxn(base):
    """Thomas's aiC_fxn wrote the limited result back to aiC.scaled_out, so aiC.VALUE (the reading every
    other program uses) stayed 0. The two LIMIT boxes (auto and manual) now write aiC.VALUE."""
    pou = re.search(r'      <pou name="aiC_fxn".*?</pou>\n', base, re.S).group(0)
    blocks = re.findall(r'<block localId="\d+" typeName="LIMIT".*?</block>', pou, re.S)
    assert len(blocks) == 2
    for b in blocks:
        assert b.count('<expression>aiC.scaled_out</expression>') == 1
        pou = pou.replace(b, b.replace('<expression>aiC.scaled_out</expression>', '<expression>aiC.VALUE</expression>'))
    return add_eno(strip_out_cpo(pou))


def patch_scan_first_scan(base):
    """Thomas's scanFirstScan_PRG reset the old vacuumControl_SFC on the first scan. That SFC is
    retired, so its network (title, comment and the SFCReset coil) is removed; the rest is unchanged."""
    pou = re.search(r'      <pou name="scanFirstScan_PRG".*?</pou>\n', base, re.S).group(0)
    net = re.search(r'            <comment localId="8".*?<variable>vacuumControl_SFC.SFCReset</variable>\n'
                    r'            </coil>\n', pou, re.S)
    assert net and net.group(0).count('<coil') == 1
    return pou.replace(net.group(0), '')


def patch_mfc_fxn(base):
    """Thomas's mfC_fxn with three fixes (see docs/logic.md, IO layer fixes)."""
    pou = re.search(r'      <pou name="mfC_fxn".*?</pou>\n', base, re.S).group(0)
    # 1. low flow limit used +1 instead of -1, so low = high and flow_ok was never TRUE
    old = 'low_limit := (mfc.allowed_variance/100 + 1) * mfc.setpoint.VALUE;'
    assert old in pou
    pou = pou.replace(old, 'low_limit := (1 - mfc.allowed_variance/100) * mfc.setpoint.VALUE;')
    # 2. flow fault delay was a fixed T#5s; use the struct's own fault_timeout (ms), set by DeviceSetup_PRG
    assert pou.count('<expression>T#5s</expression>') == 1
    pou = pou.replace('<expression>T#5s</expression>', '<expression>DINT_TO_TIME(mfc.fault_timeout)</expression>')
    # 3. the setpoint aoC_fxn output was not connected, so out_setpoint (the analog output) stayed 0
    i = pou.index('instanceName="mfc_setpoint"')
    j = pou.index('<outputVariables />', i)
    pou = pou[:j] + ('<outputVariables>\n                <variable formalParameter="out">\n'
                     '                  <connectionPointOut />\n                </variable>\n'
                     '              </outputVariables>') + pou[j + len('<outputVariables />'):]
    lid = re.search(r'<block localId="(\d+)"[^>]*instanceName="mfc_setpoint"', pou).group(1)
    new_id = max(int(x) for x in re.findall(r'localId="(\d+)"', pou) if x != '2147483647') + 1
    k = pou.index('</block>', i) + len('</block>\n')
    pou = pou[:k] + (f'            <outVariable localId="{new_id}">\n              <position x="0" y="0" />\n'
                     f'              <connectionPointIn>\n                <connection refLocalId="{lid}" formalParameter="out" />\n'
                     '              </connectionPointIn>\n              <expression>out_setpoint</expression>\n'
                     '            </outVariable>\n') + pou[k:]
    return pou


def main():
    baseline, out, sources = sys.argv[1], sys.argv[2], sys.argv[3:]
    base = open(baseline, encoding='utf-8').read()
    pou = re.search(r'      <pou name="model_PRG".*?</pou>\n', base, re.S).group(0)
    pou = strip_out_cpo(pou)
    used = [int(x) for x in re.findall(r'localId="(\d+)"', pou) if x != '2147483647']
    nid = max(used) + 1
    rungs, locals_ = '', ''
    for m, kind, bit, text in NEW_RUNGS:
        ids = list(range(nid, nid + 6))
        nid += 6
        rungs += (di_rung if kind == 'di' else do_rung)(ids, m, bit, text)
        fb = 'diC_fxn' if kind == 'di' else 'doC_fxn'
        locals_ += (f'            <variable name="{m}_fxn">\n              <type>\n'
                    f'                <derived name="{fb}" />\n              </type>\n            </variable>\n')
    pou = add_eno(pou.replace('            <rightPowerRail localId="2147483647">', rungs + '            <rightPowerRail localId="2147483647">'))
    pou = pou.replace('          </localVars>\n        </interface>', locals_ + '          </localVars>\n        </interface>', 1)
    dtypes, gvls = [], []
    text = '\n'.join(s2p.strip_block_comments(open(f, encoding='utf-8').read()) for f in sources)
    pous = [pou, add_eno(strip_out_cpo(patch_mfc_fxn(base))), patch_aic_fxn(base), patch_scan_first_scan(base)]
    for m in s2p.POU.finditer(text):
        pous.append(s2p.pou_xml(m)[2])
    s2p.parse_types_and_gvls(s2p.POU.sub('', text), dtypes, gvls)
    body = ''.join(dtypes) + ''.join(pous)
    # reuse the baseline ObjectIds so the import replaces Thomas's objects
    struct = re.search(r'<ProjectStructure>(.*)</ProjectStructure>', base, re.S).group(1)
    names = re.findall(r'(?:dataType|pou) name="(\w+)"', body)
    for n in names:
        old_id = re.search(rf'<Object Name="{n}" ObjectId="([^"]+)"', struct).group(1)
        start = body.index(f' name="{n}"')
        end = body.index('</ObjectId>', start)
        id_start = body.rindex('<ObjectId>', start, end) + len('<ObjectId>')
        body = body[:id_start] + old_id + body[end:]
    objs = keep_folders(struct, set(names))
    dtypes_xml = ''.join(x for x in re.findall(r'      <dataType .*?</dataType>\n', body, re.S))
    pous_xml = ''.join(x for x in re.findall(r'      <pou .*?</pou>\n', body, re.S))
    xml = (
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<project xmlns="http://www.plcopen.org/xml/tc6_0200">\n'
        '  <fileHeader companyName="" productName="CODESYS" productVersion="CODESYS V3.5 SP22 Patch 3" '
        'creationDateTime="2026-12-08T00:00:00" />\n'
        '  <contentHeader name="io_model">\n'
        '    <coordinateInfo>\n      <fbd><scaling x="1" y="1" /></fbd>\n      <ld><scaling x="1" y="1" /></ld>\n'
        '      <sfc><scaling x="1" y="1" /></sfc>\n    </coordinateInfo>\n  </contentHeader>\n'
        f'  <types>\n    <dataTypes>\n{dtypes_xml}    </dataTypes>\n    <pous>\n{pous_xml}    </pous>\n  </types>\n'
        '  <instances>\n    <configurations />\n  </instances>\n'
        '  <addData>\n'
        '    <data name="http://www.3s-software.com/plcopenxml/projectstructure" handleUnknown="discard">\n'
        f'      <ProjectStructure>{objs}</ProjectStructure>\n    </data>\n  </addData>\n</project>\n')
    open(out, 'w', encoding='utf-8').write(xml)
    print(f'{out}: {len(names)} objects (model_PRG has {len(NEW_RUNGS)} new rungs)')


if __name__ == '__main__':
    main()
