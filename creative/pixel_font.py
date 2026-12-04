"""Original BeanieKit 5x7 display font, built with stdlib only; never installed globally."""
import base64,hashlib,math,struct,zlib
from pathlib import Path
ROWS={
'A':['01110','10001','10001','11111','10001','10001','10001'],
'B':['11110','10001','10001','11110','10001','10001','11110'],
'C':['01111','10000','10000','10000','10000','10000','01111'],
'D':['11110','10001','10001','10001','10001','10001','11110'],
'E':['11111','10000','10000','11110','10000','10000','11111'],
'F':['11111','10000','10000','11110','10000','10000','10000'],
'G':['01111','10000','10000','10111','10001','10001','01111'],
'H':['10001','10001','10001','11111','10001','10001','10001'],
'I':['11111','00100','00100','00100','00100','00100','11111'],
'J':['00111','00010','00010','00010','10010','10010','01100'],
'K':['10001','10010','10100','11000','10100','10010','10001'],
'L':['10000','10000','10000','10000','10000','10000','11111'],
'M':['10001','11011','10101','10101','10001','10001','10001'],
'N':['10001','11001','11001','10101','10011','10011','10001'],
'O':['01110','10001','10001','10001','10001','10001','01110'],
'P':['11110','10001','10001','11110','10000','10000','10000'],
'Q':['01110','10001','10001','10001','10101','10010','01101'],
'R':['11110','10001','10001','11110','10100','10010','10001'],
'S':['01111','10000','10000','01110','00001','00001','11110'],
'T':['11111','00100','00100','00100','00100','00100','00100'],
'U':['10001','10001','10001','10001','10001','10001','01110'],
'V':['10001','10001','10001','10001','10001','01010','00100'],
'W':['10001','10001','10001','10101','10101','11011','10001'],
'X':['10001','10001','01010','00100','01010','10001','10001'],
'Y':['10001','10001','01010','00100','00100','00100','00100'],
'Z':['11111','00001','00010','00100','01000','10000','11111'],
'0':['01110','10001','10011','10101','11001','10001','01110'],
'1':['00100','01100','00100','00100','00100','00100','01110'],
'2':['01110','10001','00001','00010','00100','01000','11111'],
'3':['11110','00001','00001','01110','00001','00001','11110'],
'4':['00010','00110','01010','10010','11111','00010','00010'],
'5':['11111','10000','10000','11110','00001','00001','11110'],
'6':['01110','10000','10000','11110','10001','10001','01110'],
'7':['11111','00001','00010','00100','01000','01000','01000'],
'8':['01110','10001','10001','01110','10001','10001','01110'],
'9':['01110','10001','10001','01111','00001','00001','01110'],
' ':['00000']*7,
'?':['01110','10001','00001','00010','00100','00000','00100'],
'!':['00100','00100','00100','00100','00100','00000','00100'],
'.':['00000']*5+['00110','00110'],',':['00000']*4+['00110','00100','01000'],
':':['00000','00110','00110','00000','00110','00110','00000'],
'-':['00000']*3+['11111']+['00000']*3,
'/':['00001','00001','00010','00100','01000','10000','10000'],
'+':['00000','00100','00100','11111','00100','00100','00000'],
'&':['01100','10010','10100','01000','10101','10010','01101'],
'\'':['00100','00100','00000','00000','00000','00000','00000'],
'(' :['00010','00100','01000','01000','01000','00100','00010'],
')' :['01000','00100','00010','00010','00010','00100','01000'],
}
def pack(fmt,*args):return struct.pack('>'+fmt,*args)
def checksum(data):
 data+=b'\0'*(-len(data)%4);return sum(struct.unpack('>%dI'%(len(data)//4),data))&0xffffffff
def glyph(rows):
 contours=[]
 for y,row in enumerate(rows):
  x=0
  while x<5:
   if row[x]=='0':x+=1;continue
   end=x+1
   while end<5 and row[end]=='1':end+=1
   a,b=x*100,end*100;c,d=(6-y)*100,(7-y)*100
   contours.append([(a,c),(a,d),(b,d),(b,c)]);x=end
 if not contours:return pack('hhhhh',0,0,0,0,0),0,0
 points=[p for c in contours for p in c];xs=[p[0] for p in points];ys=[p[1] for p in points]
 raw=pack('hhhhh',len(contours),min(xs),min(ys),max(xs),max(ys))+pack('H'*len(contours),*(4*i+3 for i in range(len(contours))))+pack('H',0)+b'\1'*len(points)
 for values in [xs,ys]:raw+=pack('h'*len(values),*(v-(values[i-1] if i else 0) for i,v in enumerate(values)))
 return raw,len(points),len(contours)
def build():
 names=['?']+[c for c in ROWS if c!='?'];lookup={c:i for i,c in enumerate(names)};n=len(names);glyf=b'';offsets=[];maxPoints=maxContours=0
 for char in names:
  offsets.append(len(glyf));data,p,c=glyph(ROWS[char]);maxPoints=max(maxPoints,p);maxContours=max(maxContours,c);glyf+=data+b'\0'*(-len(data)%4)
 offsets.append(len(glyf));tables={'glyf':glyf,'loca':pack('I'*len(offsets),*offsets),'hmtx':pack('Hh',600,0)*n}
 head=bytearray(54)
 for offset,fmt,value in [(0,'I',0x10000),(4,'I',0x10000),(12,'I',0x5f0f3cf5),(18,'H',1000),(20,'Q',3875644800),(28,'Q',3875644800),(40,'h',500),(42,'h',700),(46,'H',10),(48,'h',2),(50,'h',1)]:struct.pack_into('>'+fmt,head,offset,value)
 tables['head']=bytes(head);hhea=bytearray(36)
 for offset,fmt,value in [(0,'I',0x10000),(4,'h',800),(6,'h',-200),(8,'h',100),(10,'H',600),(14,'h',100),(16,'h',500),(18,'h',1),(34,'H',n)]:struct.pack_into('>'+fmt,hhea,offset,value)
 tables['hhea']=bytes(hhea);tables['maxp']=pack('IH'+'H'*13,0x10000,n,maxPoints,maxContours,0,0,2,0,0,0,0,0,0,0,0)
 codes=list(range(32,127))+[65535];segments=len(codes);power=2**int(math.log2(segments));deltas=[(lookup.get(chr(c).upper(),0)-c)&65535 for c in codes[:-1]]+[1]
 sub=pack('7H',4,16+8*segments,0,segments*2,power*2,int(math.log2(segments)),segments*2-power*2)+pack('H'*segments,*codes)+pack('H',0)+pack('H'*segments,*codes)+pack('H'*segments,*deltas)+b'\0\0'*segments
 tables['cmap']=pack('HHHHI',0,1,3,1,12)+sub
 values={0:'Original BeanieKit pixel glyphs, 2026',1:'Beanie Pixel',2:'Regular',3:'BeaniePixel-1.0',4:'Beanie Pixel Regular',5:'Version 1.0',6:'BeaniePixel-Regular'};records=b'';strings=b''
 for key,value in values.items():
  data=value.encode('utf-16-be');records+=pack('6H',3,1,0x409,key,len(data),len(strings));strings+=data
 tables['name']=pack('HHH',0,len(values),6+12*len(values))+records+strings
 os2=bytearray(78)
 for offset,fmt,value in [(2,'h',600),(4,'H',400),(6,'H',5),(42,'I',1),(62,'H',64),(64,'H',32),(66,'H',126),(68,'h',800),(70,'h',-200),(72,'h',100),(74,'H',800),(76,'H',200)]:struct.pack_into('>'+fmt,os2,offset,value)
 os2[58:62]=b'BNKT';tables['OS/2']=bytes(os2);tables['post']=pack('IIhhIIIII',0x30000,0,-100,100,1,0,0,0,0)
 count=len(tables);power=2**int(math.log2(count));directory=b'';body=b'';position=12+16*count;headOffset=0
 for name,data in sorted(tables.items()):
  directory+=name.encode()+pack('III',checksum(data),position,len(data))
  if name=='head':headOffset=position
  body+=data+b'\0'*(-len(data)%4);position+=len(data)+(-len(data)%4)
 result=bytearray(pack('IHHHH',0x10000,count,power*16,int(math.log2(count)),count*16-power*16)+directory+body)
 struct.pack_into('>I',result,headOffset+8,(0xb1b0afba-checksum(bytes(result)))&0xffffffff)
 return bytes(result)
if __name__=='__main__':
 data=build();compressor=zlib.compressobj(9,zlib.DEFLATED,-15);compressed=compressor.compress(data)+compressor.flush();root=Path(__file__).resolve().parent;target=root/'BeaniePixel.ttf';target.write_bytes(data)
 print('Font bytes:',len(data),'compressed:',len(compressed),'SHA256:',hashlib.sha256(data).hexdigest())
 (root/'pixel_font_base64.txt').write_text(base64.b64encode(compressed).decode()+'\n')
