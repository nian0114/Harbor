#!/usr/bin/env python3
"""Real TLS peers against the exact embedded helper; no external hosts or credentials.
Run with Python >=3.9 linked to TLS 1.3 (e.g. python3.12 on macOS).
"""
import json
import os
from pathlib import Path
import queue
import secrets
import ssl
import subprocess
import sys
import tempfile
import threading
import unittest

ROOT = Path(__file__).resolve().parents[3]
SOURCE = (ROOT / 'macos/Sources/Harbor/SftpDirectHelper.swift').read_text().split('#"""\n', 1)[1].split('\n"""#', 1)[0]

class Peer:
    def __init__(self, config):
        self.process = subprocess.Popen([sys.executable, '-u', '-c', SOURCE], stdin=subprocess.PIPE,
                                        stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        self.lines = queue.Queue()
        self.events = []
        def drain():
            for line in self.process.stdout:
                value = json.loads(line)
                self.events.append(value)
                self.lines.put(value)
        self.reader = threading.Thread(target=drain, daemon=True)
        self.reader.start()
        self.process.stdin.write(json.dumps(config)+'\n')
        self.process.stdin.flush()
    def event(self):
        return self.lines.get(timeout=10)
    def wait(self):
        self.process.wait(timeout=15)
        self.reader.join(timeout=2)
        return self.process.returncode
    def close(self):
        if self.process.poll() is None:
            self.process.stdin.close()
            try: self.process.wait(timeout=4)
            except subprocess.TimeoutExpired:
                self.process.kill(); self.process.wait(timeout=4)
        for stream in (self.process.stdin,self.process.stdout,self.process.stderr):
            if not stream.closed: stream.close()

@unittest.skipUnless(ssl.HAS_TLSv1_3, 'Python must support TLS 1.3')
class DirectHelperTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.peers = []
    def tearDown(self):
        for peer in self.peers: peer.close()
        self.temp.cleanup()
    def peer(self, **config):
        config = dict(self.common, **config)
        peer = Peer(config); self.peers.append(peer)
        return peer
    def pair(self, source, destination, policy=0, reverse=False, pin=None):
        self.common = dict(token=secrets.token_hex(32), policy=policy, setup_timeout=3, idle_timeout=3)
        listener = self.peer(role='send' if reverse else 'receive', listen=True,
                             source=str(source), destination=str(destination))
        ready = listener.event()
        self.assertEqual(ready['type'], 'ready', ready)
        client = self.peer(role='receive' if reverse else 'send', listen=False,
                           source=str(source), destination=str(destination), hosts=['127.0.0.1'],
                           port=ready['port'], pin=pin or ready['pin'])
        return listener, client
    def copied(self, peers):
        for peer in peers:
            self.assertEqual(peer.wait(), 0, peer.events)
            self.assertEqual(peer.events[-1]['type'], 'done')
        self.assertEqual(peers[0].events[-1], peers[1].events[-1])
        self.assertEqual(list(self.root.glob('.harbor-direct-*')), [])
    def test_nested_directory_unicode_zero_files_and_reverse_connection(self):
        for reverse in (False, True):
            source = self.root / ('source'+str(reverse)); source.mkdir()
            (source/'nested').mkdir(); data=os.urandom(1024*1024)
            (source/'nested'/'payload').write_bytes(data)
            (source/'中文\nname').write_text('内容'); (source/'zero').touch()
            (source/'ignored-link').symlink_to(self.root/'outside')
            destination=self.root/('target'+str(reverse))
            peers=self.pair(source,destination,reverse=reverse);self.copied(peers)
            self.assertEqual((destination/'nested'/'payload').read_bytes(),data)
            self.assertEqual((destination/'中文\nname').read_text(),'内容')
            self.assertEqual((destination/'zero').stat().st_size,0)
            self.assertFalse((destination/'ignored-link').exists())
    def test_file_overwrite_skip_and_rename(self):
        source=self.root/'source.txt';source.write_text('new')
        for policy in range(3):
            target=self.root/('target'+str(policy)+'.txt');target.write_text('old')
            peers=self.pair(source,target,policy);self.copied(peers)
            receipt=peers[0].events[-1]
            self.assertEqual(target.read_text(),'new' if policy==0 else 'old')
            self.assertEqual(receipt['skipped'],policy==1)
            if policy==2:
                self.assertEqual(Path(receipt['path']).read_text(),'new')
                self.assertNotEqual(receipt['path'],str(target))
    def test_directory_merge_preserves_unrelated_files_and_modes(self):
        source=self.root/'source';source.mkdir();(source/'nested').mkdir()
        (source/'nested'/'replace').write_text('new');os.chmod(source/'nested',0o750)
        target=self.root/'target';target.mkdir();(target/'nested').mkdir()
        (target/'nested'/'replace').write_text('old');(target/'unrelated').write_text('keep')
        peers=self.pair(source,target);self.copied(peers)
        self.assertEqual((target/'unrelated').read_text(),'keep')
        self.assertEqual((target/'nested'/'replace').read_text(),'new')
        self.assertEqual((target/'nested').stat().st_mode & 0o777,0o750)
    def test_wrong_certificate_pin_never_sends_payload(self):
        source=self.root/'source';source.write_text('private payload');target=self.root/'target'
        listener,client=self.pair(source,target,pin='sha256/'+'A'*43+'=')
        self.assertNotEqual(client.wait(),0)
        self.assertEqual(client.events[-1]['code'],'certificate_mismatch')
        self.assertFalse(any(event['type']=='started' for event in client.events))
        listener.close()
        self.assertFalse(target.exists())
        self.assertEqual(list(self.root.glob('.harbor-direct-*')),[])
    def test_stdin_closure_cancels_listener_without_destination_writes(self):
        self.common=dict(token=secrets.token_hex(32),policy=0,setup_timeout=20)
        target=self.root/'target'
        listener=self.peer(role='receive',listen=True,destination=str(target))
        self.assertEqual(listener.event()['type'],'ready')
        listener.process.stdin.close()
        self.assertNotEqual(listener.wait(),0)
        self.assertEqual(listener.events[-1]['code'],'cancelled')
        self.assertFalse(target.exists())
    def test_destination_symlink_is_not_followed_during_merge(self):
        source=self.root/'source';source.mkdir();(source/'sub').mkdir();(source/'sub'/'file').write_text('new')
        outside=self.root/'outside';outside.mkdir();(outside/'file').write_text('protected')
        target=self.root/'target';target.mkdir();(target/'sub').symlink_to(outside)
        peers=self.pair(source,target)
        for peer in peers: self.assertNotEqual(peer.wait(),0)
        self.assertEqual((outside/'file').read_text(),'protected')
        self.assertEqual(list(self.root.glob('.harbor-direct-*')),[])
    def test_path_frame_and_checksum_validation_cleans_staging(self):
        # Load protocol functions without starting the helper's stdin service.
        namespace={};exec(SOURCE.split('\ntry:\n    os.umask',1)[0],namespace)
        namespace['config']={'destination':str(self.root/'target'),'policy':0,'expires':10**12}
        namespace['emit']=lambda *args,**kwargs:None
        for bad in ('../escape','/absolute','a//b','a/../b','a\0b'):
            with self.assertRaises(namespace['Failure']):namespace['relative'](bad)
        for path,digest in [('../escape','0'*64),('', '0'*64)]:
            values=iter([dict(type='file',path=path,size=1,mode=0o600,mtime=1),dict(type='digest',sha256=digest)])
            namespace['frame']=lambda *args:next(values)
            namespace['io']=lambda *args,**kwargs:b'x'
            with self.assertRaises(namespace['Failure']):namespace['receive_tree'](None)
            self.assertFalse((self.root/'target').exists())
            self.assertEqual(list(self.root.glob('.harbor-direct-*')),[])
    def test_cancel_during_payload_preserves_old_target_and_cleans_staging(self):
        source=self.root/'source'
        with source.open('wb') as stream: stream.truncate(128*1024*1024)
        target=self.root/'target';target.write_text('old')
        listener,client=self.pair(source,target)
        while listener.event()['type']!='started': pass
        listener.process.stdin.write('{"cancel":true}\n');listener.process.stdin.flush()
        self.assertNotEqual(listener.wait(),0);self.assertNotEqual(client.wait(),0)
        self.assertEqual(target.read_text(),'old')
        self.assertEqual(list(self.root.glob('.harbor-direct-*')),[])

if __name__=='__main__':unittest.main(verbosity=2)
