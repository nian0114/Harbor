#!/usr/bin/env python3
"""Real PTY lifecycle and wire tests; synthetic sessions in a private temp dir."""
import json, os, select, shutil, socket, struct, subprocess, sys, tempfile, time, unittest, zlib
from pathlib import Path
HEADER = struct.Struct('!4sBBHIQQ')

def frame(kind, payload=b'', offset=0):
    if isinstance(payload, dict): payload=json.dumps(payload).encode()
    return HEADER.pack(b'HBPT',1,ord(kind),0,len(payload),offset,0)+payload

class Peer:
    def __init__(self, proc=None, path=None):
        self.proc=proc; self.sock=None; self.buffer=bytearray()
        if path:
            self.sock=socket.socket(socket.AF_UNIX); self.sock.connect(path)
        self.fd=self.sock.fileno() if self.sock else proc.stdout.fileno()
    def send(self, kind, payload=b'', offset=0):
        data=frame(kind,payload,offset)
        if self.sock: self.sock.sendall(data)
        else: self.proc.stdin.write(data); self.proc.stdin.flush()
    def next(self, timeout=8):
        end=time.monotonic()+timeout
        while True:
            if len(self.buffer)>=28:
                magic,ver,kind,flags,size,offset,ms=HEADER.unpack(self.buffer[:28])
                assert magic==b'HBPT' and ver==1 and flags==0 and size<=131072
                if len(self.buffer)>=28+size:
                    payload=bytes(self.buffer[28:28+size]); del self.buffer[:28+size]
                    return chr(kind),payload,offset,ms
            if not select.select([self.fd],[],[],max(0,end-time.monotonic()))[0]: raise TimeoutError(bytes(self.buffer))
            data=os.read(self.fd,65536)
            if not data: raise EOFError()
            self.buffer.extend(data)
    def until(self, kind):
        records=[]
        while True:
            f=self.next();records.append(f)
            if f[0]==kind:return records
    def close(self):
        if self.sock:self.sock.close()
        else:
            self.proc.terminate();self.proc.communicate(timeout=5)

def output(records):
    return b''.join(f[1] if f[0]=='O' else zlib.decompress(f[1][4:]) if f[0]=='Z' else b'' for f in records)

class HostTests(unittest.TestCase):
    def setUp(self):
        self.root=tempfile.mkdtemp(prefix='hbpt-',dir='/tmp'); self.peers=[];self.ids=[]
        self.env=dict(os.environ,HARBOR_PERSIST_DIR=self.root,SHELL='/bin/sh')
    def tearDown(self):
        for peer in self.peers:
            try:peer.close()
            except (OSError,subprocess.SubprocessError):pass
        for identity in self.ids:
            subprocess.run([self.exe,'stop',identity],env=self.env,stdout=subprocess.DEVNULL,timeout=8)
        shutil.rmtree(self.root,ignore_errors=True)
    def start(self, identity='test', rows=31, cols=99, limit=524288):
        proc=subprocess.Popen([self.exe,'attach',identity,'--create','--rows',str(rows),'--cols',str(cols),'--cache-limit',str(limit)],env=self.env,stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.PIPE)
        peer=Peer(proc=proc);self.peers.append(peer);self.ids.append(identity)
        return peer
    def attach(self, identity='test', controller='owner', takeover=False, limit=524288):
        peer=Peer(path=self.root+'/'+identity+'.sock');self.peers.append(peer)
        peer.send('H',dict(id=identity,controller=controller,device='0123abcd',rows=31,cols=99,takeover=takeover,cache_limit=limit))
        return peer
    def hello(self, peer, identity='test', controller='owner'):
        peer.send('H',dict(id=identity,controller=controller,rows=31,cols=99));return peer.until('S')
    def wait_cached(self, kind, identity='test'):
        end=time.monotonic()+8
        while time.monotonic()<end:
            data=Path(self.root+'/'+identity+'.cache').read_bytes();offset=0
            while len(data)-offset>=28:
                _,_,t,_,length,_,_=HEADER.unpack(data[offset:offset+28])
                if len(data)-offset<28+length:break
                if chr(t)==kind:return
                offset+=28+length
            time.sleep(.02)
        raise TimeoutError('Missing cached '+kind)
    def test_detach_replay_exit_and_query(self):
        first=self.start();records=self.hello(first)
        status=json.loads(records[0][1]);self.assertEqual((status['rows'],status['cols']),(31,99))
        pid=status['pid']; first.send('I',b"printf '\\033[?1049h\\033[2JREADY\\033[?1049l'; sleep 0.3; printf 'OFFLINE-FINAL\\n'; exit 7\n")
        emitted=[]
        while b'\x1b[?1049h' not in output(emitted):emitted.append(first.next())
        first.close();self.wait_cached('X')
        info=subprocess.check_output([self.exe,'info','test'],env=self.env,timeout=8)
        state=json.loads(info);self.assertEqual(state['pid'],pid);self.assertTrue(state['ended']);self.assertEqual(state['exit_code'],7)
        second=self.attach();records=second.until('S');self.assertIn(b'OFFLINE-FINAL',output(records));self.assertIn(b'\x1b[?1049h',output(records))
        exits=[json.loads(f[1]) for f in records if f[0]=='X'];self.assertEqual(exits[-1]['exit_code'],7)
        listed=subprocess.check_output([self.exe,'list'],env=self.env,timeout=8);self.assertEqual(json.loads(listed)['id'],'test')
        mode=os.stat(self.root+'/test.cache').st_mode&0o777;self.assertEqual(mode,0o600)
    def test_busy_takeover_and_invalid_frames_do_not_kill_shell(self):
        first=self.start();self.hello(first)
        second=self.attach(controller='different');self.assertEqual(json.loads(second.next()[1])['error'],'SESSION_IN_USE')
        third=self.attach(controller='different',takeover=True);self.assertEqual(json.loads(first.until('X')[-1][1])['reason'],'taken_over');third.until('S')
        state=json.loads(subprocess.check_output([self.exe,'list'],env=self.env,timeout=8))
        self.assertTrue(state['attached'])
        self.assertEqual(state['device'],'0123abcd')
        self.assertNotIn('controller',state)
        bad=Peer(path=self.root+'/test.sock');self.peers.append(bad);bad.sock.sendall(b'WRONG'+bytes(23))
        with self.assertRaises(EOFError):bad.next()
        third.send('I',b"printf 'STILL-ALIVE\\n'\n")
        records=[]
        while b'STILL-ALIVE\r\n' not in output(records):records.append(third.next())
        refused=subprocess.run([self.exe,'cleanup','test'],env=self.env,timeout=8);self.assertEqual(refused.returncode,75)
    def test_quota_backpressure_then_expand(self):
        first=self.start(limit=65536);first.send('H',dict(id='test',controller='owner',rows=31,cols=99,cache_limit=65536));first.until('S')
        # Random terminal-safe bytes defeat compression; do not record input.
        first.send('I',b"dd if=/dev/urandom bs=4096 count=32 2>/dev/null | od -An -v -tx1; printf 'QUOTA-DONE\\n'\n")
        time.sleep(.6);first.close()
        size=os.stat(self.root+'/test.cache').st_size;self.assertLessEqual(size,65536)
        # Expansion may let the PTY finish while replay is still catching up.
        # Those frames are valid output too; S need not precede QUOTA-DONE.
        second=self.attach(limit=2097152);records=second.until('S')
        while b'QUOTA-DONE\r\n' not in output(records):records.append(second.next())
        self.assertGreater(os.stat(self.root+'/test.cache').st_size,size)
    def test_offline_completion_has_real_timing_and_exit(self):
        first=self.start();self.hello(first)
        first.send('I',b"printf '\\033]133;C\\007'; sleep 0.25; printf '\\033]133;D;3\\007'\n")
        emitted=[]
        while b'\x1b]133;C\x07' not in output(emitted):emitted.append(first.next())
        first.close();self.wait_cached('N')
        second=self.attach();records=second.until('S')
        notices=[json.loads(f[1]) for f in records if f[0]=='N']
        self.assertEqual(len(notices),1);self.assertEqual(notices[0]['exit_code'],3)
        source=next(f for f in records if f[2]==notices[0]['output_offset'])
        self.assertIn(source[0],['O','Z']);self.assertIn(b'133;D;3',output([source]))
        self.assertGreaterEqual(notices[0]['elapsed_ms'],200)
        self.assertLess(notices[0]['elapsed_ms'],2000)
    def test_stop_confirms_process_exit_and_cache_cleanup_even_at_quota(self):
        first=self.start(limit=65536)
        first.send('H',dict(id='test',controller='owner',rows=31,cols=99,cache_limit=65536));first.until('S')
        first.send('I',b"dd if=/dev/urandom bs=4096 count=128 2>/dev/null | od -An -v -tx1\n")
        deadline=time.monotonic()+8
        while time.monotonic()<deadline:
            state=json.loads(subprocess.check_output([self.exe,'info','test'],env=self.env,timeout=8))
            if state['paused']:break
            time.sleep(.02)
        self.assertTrue(state['paused'])
        result=json.loads(subprocess.check_output([self.exe,'stop','test'],env=self.env,timeout=8))
        self.assertEqual(result['reason'],'stopped');self.assertIn('exit_code',result)
        for suffix in ['cache','sock','lock']:self.assertFalse(Path(self.root+'/test.'+suffix).exists())
    def test_uninstall_stops_all_sessions_and_only_removes_owned_files(self):
        first=self.start();self.hello(first)
        other=self.start('other');self.hello(other,identity='other')
        with tempfile.TemporaryDirectory(prefix='hbpt-home-',dir='/tmp') as home:
            binary=Path(home)/'.harbor/bin/harbor-session';binary.parent.mkdir(parents=True,mode=0o700)
            binary.write_bytes(b'synthetic installed helper')
            result=subprocess.run([self.exe,'uninstall','--stop-all','--framed'],env=dict(self.env,HOME=home),capture_output=True,timeout=15)
            self.assertEqual(result.returncode,0,result.stderr)
            magic,version,kind,flags,length,offset,ms=HEADER.unpack(result.stdout[:28])
            self.assertEqual(chr(kind),'U');self.assertEqual(json.loads(result.stdout[28:]),{'ok':True})
            self.assertFalse(binary.exists());self.assertFalse(Path(self.root).exists())
        self.ids=[]
    def test_validation_and_symlink_protection(self):
        self.assertEqual(subprocess.run([self.exe,'attach','../bad'],env=self.env).returncode,64)
        outside=self.root+'/outside';Path(outside).write_bytes(b'preserve')
        os.symlink(outside,self.root+'/test.cache')
        proc=subprocess.run([self.exe,'attach','test','--create'],env=self.env,stdin=subprocess.DEVNULL,stdout=subprocess.PIPE,stderr=subprocess.PIPE,timeout=8)
        self.assertNotEqual(proc.returncode,0);self.assertEqual(Path(outside).read_bytes(),b'preserve')

if __name__=='__main__':
    HostTests.exe=os.path.abspath(sys.argv[1]);unittest.main(argv=[sys.argv[0]],verbosity=2)
