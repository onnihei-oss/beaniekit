"""Verify a built UI-test target before any launch; no model or app execution."""
from pathlib import Path
import argparse,hashlib,json,plistlib,re,struct

def digest(data):return hashlib.sha256(data).hexdigest()

def executable_identity(path):
    path=Path(path)
    if path.is_symlink() or not path.is_file() or path.stat().st_size>100_000_000:raise ValueError('Regular bounded executable required')
    data=path.read_bytes()
    if len(data)<32:raise ValueError('Truncated Mach-O header')
    magic,_,_,_,count,command_bytes,_,_=struct.unpack_from('<IiiIIIII',data)
    if magic!=0xfeedfacf or count>1000 or 32+command_bytes>len(data):raise ValueError('Unsupported Mach-O header')
    normalized=bytearray(data);cursor=32;signature=None;sections={}
    for _ in range(count):
        if cursor+8>32+command_bytes:raise ValueError('Truncated load command')
        kind,size=struct.unpack_from('<II',data,cursor)
        if size<8 or cursor+size>32+command_bytes:raise ValueError('Invalid load command')
        if kind==0x19:
            if size<72:raise ValueError('Truncated segment')
            segment=data[cursor+8:cursor+24].rstrip(b'\0')
            number=struct.unpack_from('<I',data,cursor+64)[0]
            if number>1000 or 72+80*number>size:raise ValueError('Invalid section table')
            if segment==b'__LINKEDIT':
                virtual,fileoff,filebytes=struct.unpack_from('<QQQ',data,cursor+32)
                if fileoff+filebytes!=len(data) or filebytes<=0 or not filebytes<=virtual<=(filebytes+16383)//16384*16384:
                    raise ValueError('Invalid signing-segment bounds')
                # Signing may grow only LINKEDIT's VM/file size and its tail blob.
                normalized[cursor+32:cursor+40]=b'\0'*8
                normalized[cursor+48:cursor+56]=b'\0'*8
            for index in range(number):
                offset=cursor+72+80*index
                section,owner,addr,length,fileoff,align,reloff,nreloc,flags,r1,r2,r3=struct.unpack_from('<16s16sQQIIIIIIII',data,offset)
                key=(owner.rstrip(b'\0').decode('ascii'),section.rstrip(b'\0').decode('ascii'))
                if key in sections:raise ValueError('Duplicate section')
                zero=flags&0xff in (1,0xc,0x12)
                if not zero and length and (fileoff+length>len(data) or fileoff<32+command_bytes):raise ValueError('Section outside executable data')
                sections[key]=(addr,length,fileoff,align,reloff,nreloc,flags,r1,r2,r3,None if zero else digest(data[fileoff:fileoff+length]))
        elif kind==0x1d:
            if size!=16 or signature is not None:raise ValueError('Invalid code signature command')
            start,length=struct.unpack_from('<II',data,cursor+8)
            if start<32+command_bytes or start+length!=len(data):raise ValueError('Signature must occupy the final bounded tail')
            signature=start
            normalized[cursor+8:cursor+16]=b'\0'*8
        cursor+=size
    if cursor!=32+command_bytes or signature is None or not sections:raise ValueError('Incomplete signed Mach-O')
    return dict(wholeSHA256=digest(data),unsignedPrefixSHA256=digest(normalized[:signature]),sections=sections)

def resources(root):
    root=Path(root).resolve();result={}
    if not root.is_dir():raise ValueError('Missing resource bundle')
    for path in sorted(root.rglob('*')):
        if path.is_symlink():raise ValueError('Symlink in resource bundle')
        if path.is_file():result[str(path.relative_to(root))]=digest(path.read_bytes())
    if not result:raise ValueError('Empty resource bundle')
    return result

def targets(value):
    if isinstance(value,dict):
        if 'UITargetAppPath' in value:yield value['UITargetAppPath']
        for child in value.values():yield from targets(child)
    elif isinstance(value,list):
        for child in value:yield from targets(child)

def verify(runfile,app,binary,bundle,work):
    runfile,app,binary,bundle,work=map(lambda p:Path(p).resolve(),(runfile,app,binary,bundle,work))
    if not runfile.is_relative_to(work) or not app.is_relative_to(work):raise ValueError('Target must stay in this disposable test workspace')
    raw=runfile.read_bytes();paths=list(targets(plistlib.loads(raw)))
    if len(paths)!=1 or not isinstance(paths[0],str):raise ValueError('Exactly one UI target required')
    target=paths[0].replace('__TESTROOT__',str(runfile.parent))
    if re.search(r'__[A-Z][A-Z_]*__',target) or Path(target).resolve()!=app:raise ValueError('xctestrun does not target the reviewed app')
    info=plistlib.loads((app/'Contents/Info.plist').read_bytes());name=info.get('CFBundleExecutable')
    if not isinstance(name,str) or Path(name).name!=name:raise ValueError('Invalid target executable')
    built=app/'Contents/MacOS'/name
    a,b=executable_identity(binary),executable_identity(built)
    if a['sections']!=b['sections'] or a['unsignedPrefixSHA256']!=b['unsignedPrefixSHA256']:raise ValueError('UI target executable differs beyond its signature')
    expected=resources(bundle);actual=resources(app/'Contents/Resources'/bundle.name)
    if expected!=actual:raise ValueError('UI target resources differ')
    return dict(result='PASS',xctestrun=str(runfile),xctestrunSHA256=digest(raw),targetApp=str(app),
                sourceExecutableSHA256=a['wholeSHA256'],targetExecutableSHA256=b['wholeSHA256'],
                unsignedExecutablePrefixSHA256=a['unsignedPrefixSHA256'],allCodeDataAndLinkeditBytesMatchExceptSigningSizes=True,
                sectionsCompared=len(a['sections']),resources=expected,appLaunched=False,modelsCalled=0)

if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    for name in ['xctestrun','app','binary','resources','work','receipt']:p.add_argument('--'+name,type=Path,required=True)
    a=p.parse_args();value=verify(a.xctestrun,a.app,a.binary,a.resources,a.work)
    with a.receipt.open('x') as stream:json.dump(value,stream,indent=2);stream.write('\n')
    print(json.dumps({k:v for k,v in value.items() if k!='resources'},indent=2))
