import sys
import xml.etree.ElementTree as ET
NS='{http://www.plcopen.org/xml/tc6_0200}'
r=ET.parse(sys.argv[1]).getroot()
def typ(e):
    t=e.find(NS+'type')
    if t is None: return '?'
    c=list(t)[0]; n=c.tag.replace(NS,'')
    if n=='derived': return c.get('name')
    if n=='array':
        dims=','.join(f"{d.get('lower')}..{d.get('upper')}" for d in c.findall(NS+'dimension'))
        return f"ARRAY[{dims}] OF {typ(c.find(NS+'baseType').getparent() if False else c)}" if False else f"ARRAY[{dims}] OF "+ (list(c.find(NS+'baseType'))[0].get('name') or list(c.find(NS+'baseType'))[0].tag.replace(NS,''))
    if n=='string': return f"STRING({c.get('length')})"
    return n
def vars_of(node):
    out=[]
    for v in node.iter(NS+'variable'):
        iv=v.find(NS+'initialValue/'+NS+'simpleValue')
        doc=v.find(NS+'documentation')
        d=''.join(doc.itertext()).strip() if doc is not None else ''
        out.append(f"  {v.get('name')} : {typ(v)}"+(f" := {iv.get('value')}" if iv is not None else '')+(f"  // {d}" if d else ''))
    return out
for dt in r.iter(NS+'dataType'):
    print('TYPE',dt.get('name')); print('\n'.join(vars_of(dt)))
for g in r.iter(NS+'globalVars'):
    print('GVL',g.get('name')); print('\n'.join(vars_of(g)))
