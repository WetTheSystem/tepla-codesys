import sys
import xml.etree.ElementTree as ET
NS='{http://www.plcopen.org/xml/tc6_0200}'
r=ET.parse(sys.argv[1]).getroot()
want=sys.argv[2:]
for p in r.iter(NS+'pou'):
    if p.get('name') not in want: continue
    print('=====',p.get('name'))
    ld=p.find(NS+'body/'+NS+'LD')
    if ld is None: continue
    ids={}
    for e in ld:
        tag=e.tag.replace(NS,'')
        lid=e.get('localId')
        if tag in('contact','coil'):
            v=e.find(NS+'variable'); s=v.text if v is not None else ''
            neg=e.get('negated')=='true'; st=e.get('storage') or ''
            ids[lid]=f"{tag}{'/' if neg else ''}{('('+st+')') if st else ''} {s}"
        elif tag in('inVariable','outVariable','inOutVariable'):
            ids[lid]=f"{tag} {e.find(NS+'expression').text}"
        elif tag=='block':
            ins=[]
            for iv in e.iter(NS+'variable'):
                pass
            ids[lid]=f"BLOCK {e.get('typeName')} {e.get('instanceName') or ''}"
        elif tag in('leftPowerRail','rightPowerRail','comment','vendorElement'):
            if tag=='comment': ids[lid]='// '+''.join(e.itertext()).strip()
            continue
        else: ids[lid]=tag
    for k,v in ids.items(): print('  ',v)
