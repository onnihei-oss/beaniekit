"""Verify the original deterministic font and its bounded self-contained native payload."""
import base64,importlib.util,re,struct,unittest,zlib
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
spec=importlib.util.spec_from_file_location('pixel_font',ROOT/'creative/pixel_font.py');font=importlib.util.module_from_spec(spec);spec.loader.exec_module(font)
class PixelFontTests(unittest.TestCase):
 def setUp(self):
  self.data=font.build();count=struct.unpack_from('>H',self.data,4)[0];self.tables={}
  for i in range(count):
   tag,checksum,offset,length=struct.unpack_from('>4sIII',self.data,12+i*16);self.tables[tag.decode()]=(checksum,offset,length)
 def table(self,name):
  _,offset,length=self.tables[name];return self.data[offset:offset+length]
 def test_deterministic_font_checksum_and_all_declared_tables_are_bounded(self):
  self.assertEqual(self.data,(ROOT/'creative/BeaniePixel.ttf').read_bytes());self.assertEqual(font.checksum(self.data),0xb1b0afba)
  self.assertLess(len(self.data),16000)
  for name,(checksum,offset,length) in self.tables.items():
   self.assertLessEqual(offset+length,len(self.data));self.assertEqual(offset%4,0)
   data=bytearray(self.table(name))
   if name=='head':data[8:12]=b'\0'*4
   self.assertEqual(font.checksum(bytes(data)),checksum,name)
 def test_glyph_offsets_and_contours_are_valid_and_latin_case_aliases_match(self):
  count=struct.unpack_from('>H',self.table('maxp'),4)[0];offsets=struct.unpack('>%dI'%(count+1),self.table('loca'))
  self.assertEqual(list(offsets),sorted(offsets));self.assertLessEqual(offsets[-1],len(self.table('glyf')))
  cmap=self.table('cmap');_,_,_,_,base=struct.unpack_from('>HHHHI',cmap);sub=cmap[base:];segments=struct.unpack_from('>H',sub,6)[0]//2
  end=struct.unpack_from('>%dH'%segments,sub,14);start=struct.unpack_from('>%dH'%segments,sub,16+segments*2);delta=struct.unpack_from('>%dH'%segments,sub,16+segments*4)
  mapping={a:(d+a)&65535 for a,b,d in zip(start,end,delta) if a==b}
  for char in 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789':
   gid=mapping[ord(char)];self.assertGreater(gid,0);self.assertLess(gid,count)
   glyph=self.table('glyf')[offsets[gid]:offsets[gid+1]];self.assertGreater(struct.unpack_from('>h',glyph)[0],0)
   if char.isalpha():self.assertEqual(gid,mapping[ord(char.lower())])
  space=mapping[32];self.assertEqual(struct.unpack_from('>h',self.table('glyf'),offsets[space])[0],0)
 def test_native_embedded_payload_matches_original_font_without_external_resource(self):
  source=(ROOT/'macOS/BeanieKit/UIWorkerCandidateSurface.swift').read_text()
  encoded=re.search(r'Data\(base64Encoded: "([A-Za-z0-9+/=]+)"\)',source).group(1)
  self.assertEqual(zlib.decompress(base64.b64decode(encoded),-15),self.data)
  self.assertLess(len(source.encode()),48000)
 def test_glyph_grid_is_original_fixed_size_and_binary(self):
  for char,rows in font.ROWS.items():
   self.assertEqual(len(rows),7,char)
   for row in rows:self.assertEqual(len(row),5,char);self.assertLessEqual(set(row),{'0','1'})
if __name__=='__main__':unittest.main()
