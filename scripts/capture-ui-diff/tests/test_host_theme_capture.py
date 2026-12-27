"""Hosts compound captures isolate list actions from same-caption toolbar controls."""
import io
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import Mock, patch

HERE=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(HERE))
import capture
import native
from variant_capture import APP_THEMES,HOST_LIST_VARIANTS,HOST_SEARCH_VARIANTS
try:
    from PIL import Image
except ImportError:
    Image=None


class HostThemeCaptureTests(unittest.TestCase):
    @unittest.skipIf(Image is None,'Pillow is needed for valid mock transport images')
    def test_twelve_contracts_dispatch_thirty_six_states_without_guessing_legacy_suffixes(self):
        matrix=capture.read_matrix(HERE.parents[1]/'docs/dev/ui-baseline.md')
        keys=[f'SM-V4-{n:03d}' for n in [6,7,39,40,72,73,105,106,138,139,171,172]]
        with tempfile.TemporaryDirectory() as temp:
            root=Path(temp);baseline=root/'baseline.md';out=root/'shots';app=root/'Harbor'
            baseline.write_text('## 截图矩阵表\n'+'\n'.join('| '+' | '.join([
                key+' '+matrix[key]['title'],matrix[key]['trigger'],matrix[key]['baseline_viewport'],matrix[key]['theme'],'prototype/app.js'])+' |' for key in keys))
            app.write_text('mock not launched');app.chmod(0o700);calls=[]
            def render(number,path,**options):
                states=HOST_SEARCH_VARIANTS if number==4 else HOST_LIST_VARIANTS
                self.assertIn(number,[4,5]);self.assertIn(options['host_variant'],states)
                self.assertNotIn('known_variant',options);self.assertNotIn('snippet_state',options)
                calls.append((number,options['app_theme'],options['host_variant']))
                Image.new('RGB',(1400,900),'white').save(path)
                return {'capture_method':'mock transport; no real GUI evidence'}
            browser=Mock();browser.capture.side_effect=render
            def backend(n,binary,data,path,foreground,**options):return render(n,path,**options)
            argv=['capture.py','all','--baseline',str(baseline),'--out',str(out),'--app',str(app)]
            with patch.object(sys,'argv',argv),patch.object(capture,'PLATFORM','macos'), \
                 patch.object(capture,'Prototype',return_value=browser),patch.object(capture,'capture_mac',side_effect=backend):
                self.assertEqual(capture.main(),0)
            expected=[(number,theme,phase) for theme in APP_THEMES for number,states in [(4,HOST_SEARCH_VARIANTS),(5,HOST_LIST_VARIANTS)] for phase in states]
            self.assertCountEqual(calls,expected*2)
            manifest=json.loads((out/'manifest.json').read_text())
            for key in keys:
                for target in ['proto','macos']:
                    result=manifest['scenes'][key][target]
                    self.assertEqual(result['recipe_binding']['variant_parameter'],'host_variant')
                    self.assertEqual(len(result['variants']),3);self.assertEqual(len(result['artifacts']),4)
                    self.assertEqual(result['verification']['status'],'not_run')

    def fixture(self,*,bad_hit=False):
        rows=[];commands=[];state={'theme':'harbor-light','list':False,'query':'','focus':'','drawer':False,'extra_tab':False}
        def visible():return [] if state['query'] else rows
        def dev(command):
            commands.append(command)
            if command=='state':return json.dumps({'tabs':[{'id':'vault'},{'id':'sftp'}]+([{'id':'unexpected'}] if state['extra_tab'] else [])})
            if command.startswith('mkobj host|'):
                row=dict(part.split('=',1) for part in command.split('|')[1:]);row['id']='host'+str(len(rows));rows.append(row)
                return 'OK id='+row['id']
            if command.startswith('host-sel '):state['drawer']=True
            if command=='select-sidebar 0':state['drawer']=False
            if command.startswith('ui-click id=appearance-app-theme-'):state['theme']=command.removeprefix('ui-click id=appearance-app-theme-')
            if command=='ui-click id=hosts-mode-list':state['list']=True
            if command=='ui-click id=hosts-mode':state['list']=False
            if command=='ui-focus id=hosts-search':state['focus']='hosts-search'
            if command.startswith('dialog-fill hosts-search '):
                state['query']=command.split(' ',2)[2]
                state['selection']='{0, 3}'
            if command=='postkey right --window 5':state['selection']='{3, 0}'
            if command=='ui-click id=hosts-empty-clear':state['query']='';state['selection']='{0, 0}'
            if command=='ui-focus-info':return json.dumps({'id':state['focus'],'window':5,'selection':state.get('selection','{0, 0}')})
            if command=='dialogs':return '[]'
            if command.startswith('ui-hover ') and command.endswith(' --hit'):return 'target=NSView' if bad_hit else 'target=HBtn'
            if command.startswith('ui-info '):
                selector=command.removeprefix('ui-info ')
                if selector.startswith('id=appearance-app-theme-'):return '[{}]'
                if selector=='class=HostsPage':return json.dumps([{'backgroundColor':APP_THEMES[state['theme']][1]}])
                if selector=='class=HostCard':return json.dumps([] if state['list'] else [{'id':'host-card-'+r['id']} for r in visible()])
                if selector=='class=HostRowView':return json.dumps([{'id':'host-row-'+r['id']} for r in visible()] if state['list'] else [])
                if selector=='id=hosts-search':return json.dumps([{'text':state['query']}])
                if selector=='id=hosts-empty-clear':return '[{}]' if state['query'] else '[]'
                if selector=='id=hosts-table':return json.dumps([{'rowCount':len(visible())}] if state['list'] else [])
                if selector=='class=HostTagLabel':return json.dumps([{'text':r['group']} for r in rows] if state['list'] else [])
                if selector=='id=host-drawer':return '[{}]' if state['drawer'] else '[]'
                if selector.startswith('id=host-row-'):return '[{"window":5,"frame":"{{200,450},{1000,52}}"}]'
                if selector=='class=HBtn':return json.dumps(state.get('buttons',[
                    {'window':5,'text':'连接','frame':'{{600,800},{70,30}}'},
                    {'window':5,'text':'连接','frame':'{{1120,461},{68,30}}'}]))
            return 'OK'
        return dev,commands,state

    def wait(self,dev,command,predicate,timeout=6):
        value=dev(command)
        if not predicate(value):raise RuntimeError('State not reached: '+command)
        return value

    def test_native_thirty_six_states_preserve_ids_and_tabs_and_only_hover_the_scoped_action(self):
        for theme in APP_THEMES:
            for phase in (*HOST_LIST_VARIANTS,*HOST_SEARCH_VARIANTS):
                number=5 if phase in HOST_LIST_VARIANTS else 4
                with self.subTest(theme=theme,phase=phase),patch.object(native,'wait_state',side_effect=self.wait):
                    dev,commands,state=self.fixture()
                    native.mac_recipe(number,dev,Path('/tmp'),app_theme=theme,host_variant=phase)
                    check=capture.complete_mac_capture(dev)['capture_state_checks']
                    self.assertEqual(check['visible_count'],0 if phase=='no-match' else 6)
                    self.assertEqual(check['query'],'???' if phase=='no-match' else '')
                    self.assertEqual('ui-click id=hosts-empty-clear' in commands,phase=='clear-filter')
                    self.assertEqual([c for c in commands if c.endswith(' --hit')],['ui-hover id=host-row-host1 --at 954.0 26.0 --hit'] if phase=='action-hover' else [])
                    self.assertFalse(any(c.startswith(('connect ','newtab','ui-click text=连接','ui-pointer-click ')) for c in commands))
                    state['extra_tab']=True
                    with self.assertRaisesRegex(RuntimeError,'started a session'):dev.finalize_capture()

    def test_search_caret_is_at_end_before_and_after_capture(self):
        for phase in HOST_SEARCH_VARIANTS:
            with self.subTest(phase=phase), patch.object(native,'wait_state',side_effect=self.wait):
                dev,commands,state=self.fixture()
                native.mac_recipe(4,dev,Path('/tmp'),app_theme='harbor-light',host_variant=phase)
                self.assertEqual(commands.count('postkey right --window 5'), int(phase!='search-focus'))
                check=dev.finalize_capture()['capture_state_checks']
                self.assertEqual(check['selection'], '{3, 0}' if phase=='no-match' else '{0, 0}')
                state['selection']='{0, 3}'
                with self.assertRaisesRegex(RuntimeError,'selection'):dev.after_capture()
                state['focus']='other-field'
                with self.assertRaisesRegex(RuntimeError,'focus'):dev.finalize_capture()

    def test_english_connect_hover_requires_one_button_in_the_actual_row_and_window(self):
        button = {'window': 5, 'text': 'Connect', 'frame': '{{1120,461},{68,30}}'}
        for count in (1, 0, 2):
            with self.subTest(count=count), patch.object(native, 'wait_state', side_effect=self.wait):
                dev, commands, state = self.fixture()
                state['buttons'] = [dict(button, window=7), dict(button, text='Edit'),
                                    dict(button, frame='{{600,800},{70,30}}')] + [button] * count
                if count != 1:
                    with self.assertRaisesRegex(RuntimeError, 'Cannot identify'):
                        native.mac_recipe(5, dev, Path('/tmp'), app_theme='nordic-mist', host_variant='action-hover')
                    self.assertFalse(any(c.endswith(' --hit') for c in commands))
                    continue
                native.mac_recipe(5, dev, Path('/tmp'), app_theme='nordic-mist', host_variant='action-hover')
                target = capture.complete_mac_capture(dev)['capture_state_checks']['row_hover_target']
                self.assertEqual(target['button_text'], 'Connect')
                self.assertEqual(target['receipt'], 'target=HBtn')
                self.assertIn('ui-hover id=host-row-host1 --at 954.0 26.0 --hit', commands)

    def test_missing_hit_hook_is_blocked_without_falling_back_to_the_toolbar_button(self):
        dev,commands,_=self.fixture(bad_hit=True)
        with patch.object(native,'wait_state',side_effect=self.wait):
            with self.assertRaisesRegex(RuntimeError,'capture_target_unavailable'):
                native.mac_recipe(5,dev,Path('/tmp'),app_theme='harbor-light',host_variant='action-hover')
        self.assertFalse(any(c.startswith(('ui-hover text=连接','ui-click text=连接')) for c in commands))

    def test_wire_and_wrong_role_guards_keep_legacy_requests_unchanged(self):
        browser=capture.Prototype.__new__(capture.Prototype);browser.mode='mac'
        browser.process=Mock(stdin=io.StringIO());browser.receive=Mock(return_value={'ok':True})
        browser.capture(5,Path('/tmp/not-written.png'),app_theme='harbor-light',host_variant='action-hover')
        browser.capture(5,Path('/tmp/not-written.png'))
        rows=[json.loads(line) for line in browser.process.stdin.getvalue().splitlines()]
        self.assertEqual(rows[0]['hostVariant'],'action-hover');self.assertNotIn('hostVariant',rows[1])
        for number,options in [(4,{'app_theme':'harbor-light','host_variant':'row-hover'}),
                               (5,{'app_theme':'harbor-light','host_variant':'search-focus'}),
                               (5,{'host_variant':'row-hover'})]:
            dev=Mock()
            with self.assertRaises(ValueError):native.mac_recipe(number,dev,Path('/tmp'),**options)
            dev.assert_not_called()

    @unittest.skipUnless(shutil.which('node'),'Node is needed for real prototype recipe dispatch')
    def test_prototype_search_clear_uses_the_actual_button_and_list_uses_the_correct_view(self):
        script=r'''
const fs=require('fs'),recipe=eval('('+fs.readFileSync(process.argv[1],'utf8')+')');global.palette=()=>{};global.Event=class {};
(async()=>{const results=[];
 for(const phase of ['row-hover','action-hover','group-tag','search-focus','no-match','clear-filter']){
  const calls=[];let query='',view='grid';global.S={prefs:{},tabs:[{id:'vault'},{id:'sftp'}]};global.$=s=>s.startsWith('#modeSwitch')?{click(){}}:document.querySelector(s);
  const input={value:'',focus(){document.activeElement=this;},dispatchEvent(){A.filt('hosts',this.value);}};
  global.document={body:{dataset:{}},activeElement:null,
   querySelector:s=>s==='#quickInput'?input:s==='.empty button'&&query?{click(){calls.push(['clear-button']);A.filt('hosts','');A.hostTagSet('all');}}:null,
   querySelectorAll:s=>s==='tr.host-row .tag'?[{textContent:'prod'}]:query?[]:Array.from({length:6},()=>({}))};
  global.A={setPref:(key,value)=>{S.prefs[key]=value;document.body.dataset.appTheme=value;},
   section:name=>calls.push(['section',name]),hostTagSet:v=>calls.push(['group',v]),hostViewSet:v=>{view=v;calls.push(['view',v]);},
   filt:(key,value)=>{query=value;input.value=value;calls.push(['filter',value]);}};
  await recipe({id:['row-hover','action-hover','group-tag'].includes(phase)?5:4,mode:'mac',appTheme:'warm-sand',hostVariant:phase,advance:async()=>{}});
  results.push({phase,query,view,clear:calls.some(c=>c[0]==='clear-button')});
 }
 process.stdout.write(JSON.stringify(results));
})().catch(e=>{console.error(e);process.exit(1)});
'''
        result=subprocess.run([shutil.which('node'),'-e',script,str(HERE/'prototype.js')],capture_output=True,text=True,check=True,timeout=10)
        rows=json.loads(result.stdout)
        for row in rows:
            self.assertEqual(row['view'],'list' if row['phase'] in HOST_LIST_VARIANTS else 'grid')
            self.assertEqual(row['query'],'???' if row['phase']=='no-match' else '')
            self.assertEqual(row['clear'],row['phase']=='clear-filter')


if __name__=='__main__':unittest.main()
