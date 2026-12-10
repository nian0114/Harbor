#!/usr/bin/env python3
import struct,sys,tempfile,unittest
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from artifacts import verify_static_elf

class ArtifactTests(unittest.TestCase):
    def setUp(self):
        self.directory=tempfile.TemporaryDirectory();self.path=Path(self.directory.name)/'host'
    def tearDown(self): self.directory.cleanup()
    def elf(self,kind=1,machine=62):
        data=bytearray(160);data[:7]=b'\x7fELF\x02\x01\x01'
        struct.pack_into('<HHIQQ',data,16,2,machine,1,0x401000,64)
        struct.pack_into('<HHH',data,52,64,56,1)
        struct.pack_into('<IIQQQQQQ',data,64,kind,5,128,0x401000,0x401000,32,32,4096)
        return data
    def check(self,data):
        self.path.write_bytes(data);return verify_static_elf(self.path,'x86_64')
    def test_static_executable_has_no_glibc_requirement(self):
        self.assertFalse(self.check(self.elf())['glibc_required'])
    def test_loader_and_shared_dependencies_are_rejected(self):
        with self.assertRaisesRegex(ValueError,'PT_INTERP'):self.check(self.elf(kind=3))
        data=self.elf(kind=2);struct.pack_into('<qQ',data,128,1,0)
        with self.assertRaisesRegex(ValueError,'DT_NEEDED'):self.check(data)
    def test_stale_architecture_truncation_and_glibc_versions_are_rejected(self):
        for data in [self.elf(machine=183),self.elf()[:110],b'not ELF',self.elf()+b'GLIBC_2.38']:
            with self.assertRaises(ValueError):self.check(data)

if __name__=='__main__':unittest.main()
