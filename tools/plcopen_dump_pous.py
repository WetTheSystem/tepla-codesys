import sys
import xml.etree.ElementTree as ET
NS='{http://www.plcopen.org/xml/tc6_0200}'
r=ET.parse(sys.argv[1]).getroot()
for p in r.iter(NS+'pou'):
    print('='*10,p.get('name'),p.get('pouType'))
    iface=p.find(NS+'interface')
    if iface is not None:
        for sec in iface:
            names=[f"{v.get('name')}:{(list(v.find(NS+'type'))[0].get('name') or list(v.find(NS+'type'))[0].tag.replace(NS,''))}" for v in sec.iter(NS+'variable')]
            if names: print(' ',sec.tag.replace(NS,''),', '.join(names))
    b=p.find(NS+'body')
    st=b.find(NS+'ST') if b is not None else None
    if st is not None: print(''.join(st.itertext()).strip())
    sfc=b.find(NS+'SFC') if b is not None else None
    if sfc is not None:
        for e in sfc:
            tag=e.tag.replace(NS,'')
            if tag in('step','transition','actionBlock','selectionDivergence','selectionConvergence','jumpStep'):
                nm=e.get('name') or ''
                cond=e.find(NS+'condition')
                c=''
                if cond is not None:
                    c=' cond='+' '.join(x.strip() for x in cond.itertext() if x.strip())
                    ref=cond.find(NS+'reference')
                    if ref is not None: c=' cond='+ref.get('name')
                acts=''
                if tag=='actionBlock':
                    acts=' '.join(f"{a.get('qualifier')}:{a.find(NS+'reference').get('name') if a.find(NS+'reference') is not None else 'inline'}" for a in e.findall(NS+'action'))
                print(f"  [{tag}] {e.get('localId')} {nm}{c} {acts} {e.get('targetName') or ''}")
    for a in p.iter(NS+'action'):
        ab=a.find(NS+'body')
        if a.get('name') and ab is not None:
            t=''.join(ab.itertext()).strip()
            print(f"  --ACTION {a.get('name')}:\n{t[:1500]}")
    for t in p.iter(NS+'transition'):
        if t.get('name') and t.find(NS+'body') is not None:
            print(f"  --TRANS {t.get('name')}: {''.join(t.find(NS+'body').itertext()).strip()}")
