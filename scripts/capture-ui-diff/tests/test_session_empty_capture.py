"""The Sessions empty scene must not start or destroy a real terminal."""
import io
import json
from pathlib import Path
import shutil
import subprocess
import sys
import unittest
from unittest.mock import Mock

HERE=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(HERE))
from capture import Prototype
from native import mac_recipe


class SessionEmptyCaptureTests(unittest.TestCase):
    def test_explicit_wire_state_keeps_legacy_local_capture_unchanged(self):
        browser=Prototype.__new__(Prototype)
        browser.mode='mac';browser.process=Mock(stdin=io.StringIO())
        browser.receive=Mock(return_value={'ok':True})
        browser.capture(16,Path('/tmp/not-created.png'),session_state='empty')
        browser.capture(16,Path('/tmp/not-created.png'))
        requests=[json.loads(line) for line in browser.process.stdin.getvalue().splitlines()]
        self.assertEqual(requests[0]['sessionState'],'empty')
        self.assertNotIn('sessionState',requests[1])

    def test_native_scene_uses_navigation_and_rejects_missing_empty_or_existing_cards(self):
        for empty,cards,valid in [([{}],[],True),([],[],False),([{}],[{}],False)]:
            calls=[]
            def dev(command):
                calls.append(command)
                if command=='ui-info class=SessionsPage':return '[{}]'
                if command=='ui-info id=sessions-empty':return json.dumps(empty)
                if command=='ui-info class=SessionCard':return json.dumps(cards)
                raise AssertionError('Unexpected mutating action: '+command)
            def run(command):
                if command=='select-sidebar 9':calls.append(command);return 'OK'
                return dev(command)
            if valid:
                self.assertIsNone(mac_recipe(16,run,Path('/tmp'),session_state='empty'))
                self.assertEqual(run.after_capture()['actual_sessions_empty_state'],'passed')
            else:
                with self.assertRaisesRegex(RuntimeError,'actual empty state'):
                    mac_recipe(16,run,Path('/tmp'),session_state='empty')
            self.assertEqual(calls[0],'select-sidebar 9')
        dev=Mock()
        with self.assertRaises(ValueError):mac_recipe(43,dev,Path('/tmp'),session_state='empty')
        dev.assert_not_called()

    @unittest.skipUnless(shutil.which('node'),'Node is required for prototype recipe actions')
    def test_actual_prototype_empty_route_does_not_open_local_or_hide_existing_sessions(self):
        script=r'''
const fs=require('fs');const recipe=eval('('+fs.readFileSync(process.argv[1],'utf8')+')');
global.palette=()=>{};global.$=()=>({click(){},getClientRects:()=>[1]});
(async()=>{
 const rows=[];
 for(const sessionState of [null,'empty']){
  const actions=[];global.sessionTabs=()=>[];
  global.A={section:v=>actions.push(['section',v]),openLocal:()=>actions.push(['local'])};
  await recipe({id:16,sessionState,mode:'mac',advance:async()=>{},findLines:[]});rows.push(actions.slice());
 }
 global.sessionTabs=()=>[{type:'term'}];let blocked=false;
 try{await recipe({id:16,sessionState:'empty',mode:'mac',advance:async()=>{},findLines:[]});}catch{blocked=true;}
 process.stdout.write(JSON.stringify({rows,blocked}));
})().catch(e=>{console.error(e);process.exit(1)});
'''
        result=subprocess.run([shutil.which('node'),'-e',script,str(HERE/'prototype.js')],capture_output=True,text=True,check=True,timeout=10)
        data=json.loads(result.stdout)
        self.assertEqual(data['rows'],[[['section','sessions'],['local']],[['section','sessions']]])
        self.assertTrue(data['blocked'])


if __name__=='__main__':unittest.main()
