#!/usr/bin/env python3
"""Convert CODESYS declaration files (TYPE ... END_TYPE, VAR_GLOBAL ... END_VAR) into a
PLCopenXML file that CODESYS can import (Project > Import PLCopenXML).

Supported subset:
  - {attribute 'name'} / {attribute 'name' := 'value'} pragmas in front of a TYPE or VAR_GLOBAL
  - TYPE X : STRUCT ... END_STRUCT END_TYPE (a UNION is skipped with a note: CODESYS won't import one)
  - TYPE X : (A := 0, B := 1) INT; END_TYPE
  - VAR_GLOBAL [CONSTANT | PERSISTENT RETAIN | RETAIN] ... END_VAR followed by `// object: NAME`
  - members `name : TYPE [:= init];  // comment` where TYPE is elementary, STRING(n),
    ARRAY[a..b] OF T (one dimension) or a derived type name
  - FUNCTION_BLOCK / PROGRAM / FUNCTION name [: RETURN_TYPE] with VAR_INPUT, VAR_OUTPUT,
    VAR_IN_OUT, VAR, VAR_TEMP sections (optionally CONSTANT) and an ST body

Objects from each input file go in a sub-folder named after the file (leading digits and
underscores dropped), e.g. 30_alarms.st -> FOLDER_NAME/alarms. Block comments (* *) are
stripped, so use // comments in bodies.

Usage: st2plcopen.py OUT.xml FOLDER_NAME IN1.st [IN2.st ...]
"""
import re
import sys
import uuid
from xml.sax.saxutils import escape, quoteattr

ELEMENTARY = {
    'BOOL', 'BYTE', 'WORD', 'DWORD', 'LWORD', 'SINT', 'INT', 'DINT', 'LINT', 'USINT', 'UINT',
    'UDINT', 'ULINT', 'REAL', 'LREAL', 'TIME', 'DATE', 'DT', 'TOD', 'LTIME',
}
NS_UUID = uuid.UUID('6d1f2a8e-4b8c-4c51-9a55-7e0c1b2a3d4e')


def enum_doc(body):
    lines = []
    for line in body.splitlines():
        m = re.match(r'\s*(\w+)\s*:=\s*([-\w]+)\s*,?\s*//\s*(.*)', line)
        if m:
            lines.append(f'{m.group(1)} ({m.group(2)}): {m.group(3).strip()}')
    return '\n'.join(lines)


def strip_block_comments(text):
    return re.sub(r'\(\*.*?\*\)', '', text, flags=re.S)


def parse_attrs(block):
    return re.findall(r"\{attribute\s+'([^']+)'(?:\s*:=\s*'([^']*)')?\s*\}", block)


def split_top(s, sep=','):
    out, depth, cur, q = [], 0, '', False
    for ch in s:
        if ch == "'":
            q = not q
        if not q and ch in '[(':
            depth += 1
        if not q and ch in '])':
            depth -= 1
        if ch == sep and depth == 0 and not q:
            out.append(cur)
            cur = ''
        else:
            cur += ch
    if cur.strip():
        out.append(cur)
    return [x.strip() for x in out]


def type_xml(t, ind):
    t = t.strip()
    pad = ' ' * ind
    m = re.fullmatch(r'STRING\s*\(\s*(\d+)\s*\)', t, re.I)
    if m:
        return f'{pad}<string length="{m.group(1)}" />\n'
    if t.upper() == 'STRING':
        return f'{pad}<string />\n'
    m = re.fullmatch(r'ARRAY\s*\[\s*(-?\w+)\s*\.\.\s*(-?\w+)\s*\]\s*OF\s+(.+)', t, re.I)
    if m:
        return (f'{pad}<array>\n{pad}  <dimension lower="{m.group(1)}" upper="{m.group(2)}" />\n'
                f'{pad}  <baseType>\n{type_xml(m.group(3), ind + 4)}{pad}  </baseType>\n{pad}</array>\n')
    if t.upper() in ELEMENTARY:
        return f'{pad}<{t.upper()} />\n'
    return f'{pad}<derived name={quoteattr(t)} />\n'


def init_xml(v, ind):
    pad = ' ' * ind
    v = v.strip()
    if v.startswith('[') and v.endswith(']'):
        items = ''.join(f'{pad}    <value>\n{pad}      <simpleValue value={quoteattr(x)} />\n{pad}    </value>\n'
                        for x in split_top(v[1:-1]))
        return f'{pad}<initialValue>\n{pad}  <arrayValue>\n{items}{pad}  </arrayValue>\n{pad}</initialValue>\n'
    return f'{pad}<initialValue>\n{pad}  <simpleValue value={quoteattr(v)} />\n{pad}</initialValue>\n'


DECL = re.compile(r'^\s*(\w+)\s*:\s*(.+?)\s*(?::=\s*(.+?))?\s*;\s*(?://\s*(.*))?$')


def parse_members(body):
    members = []
    for line in body.splitlines():
        s = line.strip()
        if not s or s.startswith('//'):
            continue
        m = DECL.match(line)
        if not m:
            raise SystemExit(f'cannot parse declaration: {line!r}')
        members.append(m.groups())
    return members


def var_xml(name, typ, init, doc, ind):
    pad = ' ' * ind
    x = f'{pad}<variable name={quoteattr(name)}>\n{pad}  <type>\n{type_xml(typ, ind + 4)}{pad}  </type>\n'
    if init:
        x += init_xml(init, ind + 2)
    if doc:
        x += (f'{pad}  <documentation>\n{pad}    <xhtml xmlns="http://www.w3.org/1999/xhtml">'
              f'{escape(doc)}</xhtml>\n{pad}  </documentation>\n')
    return x + f'{pad}</variable>\n'


def add_data(attrs, oid, ind):
    pad = ' ' * ind
    x = f'{pad}<addData>\n'
    if attrs:
        a = ''.join(f'{pad}      <Attribute Name={quoteattr(n)} Value={quoteattr(v)} />\n' for n, v in attrs)
        x += (f'{pad}  <data name="http://www.3s-software.com/plcopenxml/attributes" handleUnknown="implementation">\n'
              f'{pad}    <Attributes>\n{a}{pad}    </Attributes>\n{pad}  </data>\n')
    x += (f'{pad}  <data name="http://www.3s-software.com/plcopenxml/objectid" handleUnknown="discard">\n'
          f'{pad}    <ObjectId>{oid}</ObjectId>\n{pad}  </data>\n')
    return x + f'{pad}</addData>\n'


def parse_types_and_gvls(text, dtypes, gvls):
    objects = []
    pattern = re.compile(
        r'((?:\{attribute[^}]*\}\s*)*)'
        r'(TYPE\s+(\w+)\s*:\s*(.*?)END_TYPE'
        r'|VAR_GLOBAL\b([^\n]*)\n(.*?)END_VAR\s*//\s*object:\s*(\w+))',
        re.S)
    for m in pattern.finditer(text):
        attrs = parse_attrs(m.group(1))
        if m.group(3):
            name, body = m.group(3), m.group(4).strip()
            oid = uuid.uuid5(NS_UUID, 'type:' + name)
            objects.append((name, oid))
            if body.upper().startswith('UNION'):
                # CODESYS refuses <union> in PLCopenXML, so a UNION is left out: make it by hand
                print(f'note: {name} is a UNION and is NOT in the XML. Create it by hand (Add Object > DUT > Union).')
                objects.pop()
                continue
            if body.upper().startswith('STRUCT'):
                inner = re.sub(r'^STRUCT|END_STRUCT\s*$', '', body, flags=re.I).strip()
                vs = ''.join(var_xml(n, t, i, d, 12) for n, t, i, d in parse_members(inner))
                base = f'        <struct>\n{vs}        </struct>\n'
            else:
                em = re.fullmatch(r'\((.*)\)\s*(\w+)?\s*;?', body, re.S)
                if not em:
                    raise SystemExit(f'cannot parse type {name}')
                vals = ''
                for item in split_top(re.sub(r'//[^\n]*', '', em.group(1))):
                    k, _, v = item.partition(':=')
                    vals += f'            <value name={quoteattr(k.strip())} value={quoteattr(v.strip())} />\n'
                bt = (f'          <baseType>\n            <{em.group(2).upper()} />\n          </baseType>\n'
                      if em.group(2) else '')
                base = f'        <enum>\n          <values>\n{vals}          </values>\n{bt}        </enum>\n'
            doc = '' if body.upper().startswith('STRUCT') else enum_doc(em.group(1))
            docx = (f'        <documentation>\n          <xhtml xmlns="http://www.w3.org/1999/xhtml">{escape(doc)}</xhtml>\n'
                    f'        </documentation>\n') if doc else ''
            dtypes.append(f'      <dataType name={quoteattr(name)}>\n        <baseType>\n{base}        </baseType>\n'
                          f'{add_data(attrs, oid, 8)}{docx}      </dataType>\n')
        else:
            qual, body, name = m.group(5).upper(), m.group(6), m.group(7)
            oid = uuid.uuid5(NS_UUID, 'gvl:' + name)
            objects.append((name, oid))
            flags = ''.join(f' {k}="true"' for k in ('constant', 'retain', 'persistent') if k.upper() in qual)
            vs = ''.join(var_xml(n, t, i, d, 8) for n, t, i, d in parse_members(body))
            gvls.append(f'      <globalVars name={quoteattr(name)}{flags}>\n{vs}{add_data(attrs, oid, 8)}'
                        f'      </globalVars>\n')
    return objects


POU = re.compile(
    r'((?:\{attribute[^}]*\}\s*)*)'
    r'\b(FUNCTION_BLOCK|PROGRAM|FUNCTION)\s+(\w+)\s*(?::\s*(\w+(?:\(\d+\))?))?(.*?)\bEND_\2\b', re.S)
VARSEC = re.compile(r'^\s*(VAR_INPUT|VAR_OUTPUT|VAR_IN_OUT|VAR_TEMP|VAR)\b([^\n]*)\n(.*?)^\s*END_VAR[^\n]*\n?',
                    re.S | re.M)
SECTION_TAG = {'VAR_INPUT': 'inputVars', 'VAR_OUTPUT': 'outputVars', 'VAR_IN_OUT': 'inOutVars',
               'VAR': 'localVars', 'VAR_TEMP': 'tempVars'}
POU_TYPE = {'FUNCTION_BLOCK': 'functionBlock', 'PROGRAM': 'program', 'FUNCTION': 'function'}


def pou_xml(m):
    attrs, kind, name, ret, inner = parse_attrs(m.group(1)), m.group(2), m.group(3), m.group(4), m.group(5)
    oid = uuid.uuid5(NS_UUID, 'pou:' + name)
    iface = '' if not ret else f'          <returnType>\n{type_xml(ret, 12)}          </returnType>\n'
    pos = 0
    while True:
        v = VARSEC.match(inner, pos)
        if not v:
            # allow blank lines and // comments between sections
            gap = re.match(r'(?:[ \t]*(?://[^\n]*)?\n)+', inner[pos:])
            if gap and VARSEC.match(inner, pos + gap.end()):
                pos += gap.end()
                continue
            break
        tag = SECTION_TAG[v.group(1).upper()]
        const = ' constant="true"' if 'CONSTANT' in v.group(2).upper() else ''
        vs = ''.join(var_xml(n, t, i, d, 12) for n, t, i, d in parse_members(v.group(3)))
        iface += f'          <{tag}{const}>\n{vs}          </{tag}>\n'
        pos = v.end()
    body = inner[pos:].strip('\n')
    return name, oid, (
        f'      <pou name={quoteattr(name)} pouType="{POU_TYPE[kind]}">\n'
        f'        <interface>\n{iface}        </interface>\n'
        f'        <body>\n          <ST>\n            <xhtml xmlns="http://www.w3.org/1999/xhtml">{escape(body)}</xhtml>\n'
        f'          </ST>\n        </body>\n{add_data(attrs, oid, 8)}      </pou>\n')


def folder_xml(name, children, ind):
    pad = ' ' * ind
    return f'{pad}<Folder Name={quoteattr(name)}>\n{children}{pad}</Folder>\n'


def main():
    out, folder, files = sys.argv[1], sys.argv[2], sys.argv[3:]
    dtypes, gvls, pous, subfolders = [], [], [], ''
    for f in files:
        text = strip_block_comments(open(f, encoding='utf-8').read())
        objects = []
        for m in POU.finditer(text):
            name, oid, x = pou_xml(m)
            pous.append(x)
            objects.append((name, oid))
        text = POU.sub('', text)
        objects += parse_types_and_gvls(text, dtypes, gvls)
        objs = ''.join(f'            <Object Name={quoteattr(n)} ObjectId="{o}" />\n' for n, o in objects)
        sub = re.sub(r'^[\d_]+', '', f.rsplit('/', 1)[-1].rsplit('.', 1)[0])
        subfolders += folder_xml(sub, objs, 10) if len(files) > 1 else objs
    xml = (
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<project xmlns="http://www.plcopen.org/xml/tc6_0200">\n'
        '  <fileHeader companyName="" productName="CODESYS" productVersion="CODESYS V3.5 SP22 Patch 3" '
        'creationDateTime="2026-12-08T00:00:00" />\n'
        f'  <contentHeader name={quoteattr(folder)}>\n'
        '    <coordinateInfo>\n      <fbd><scaling x="1" y="1" /></fbd>\n      <ld><scaling x="1" y="1" /></ld>\n'
        '      <sfc><scaling x="1" y="1" /></sfc>\n    </coordinateInfo>\n  </contentHeader>\n'
        f'  <types>\n    <dataTypes>\n{"".join(dtypes)}    </dataTypes>\n    <pous>\n{"".join(pous)}    </pous>\n  </types>\n'
        '  <instances>\n    <configurations />\n  </instances>\n'
        '  <addData>\n'
        # the TC6 <data> element holds exactly one child, so each GVL gets its own wrapper
        + ''.join('    <data name="http://www.3s-software.com/plcopenxml/globalvars" handleUnknown="implementation">\n'
                  f'{g}    </data>\n' for g in gvls) +
        '    <data name="http://www.3s-software.com/plcopenxml/projectstructure" handleUnknown="discard">\n'
        f'      <ProjectStructure>\n        <Folder Name={quoteattr(folder)}>\n{subfolders}        </Folder>\n'
        '      </ProjectStructure>\n    </data>\n  </addData>\n</project>\n')
    open(out, 'w', encoding='utf-8').write(xml)
    print(f'{out}: {len(dtypes)} types, {len(gvls)} GVLs, {len(pous)} POUs')


if __name__ == '__main__':
    main()
