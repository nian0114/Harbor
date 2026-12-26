"""Snippet skin captures hold real event phases and cancel without sending."""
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
from variant_capture import APP_THEMES,SNIPPET_VARIANTS
try:
    from PIL import Image
except ImportError:
    Image=None


class SnippetThemeCaptureTests(unittest.TestCase):
    @unittest.skipIf(Image is None,'Pillow is needed for mock transport images')
    def test_six_contracts_dispatch_thirty_independent_states_with_the_snippet_parameter(self):
        matrix=capture.read_matrix(HERE.parents[1]/'docs/dev/ui-baseline.md')
        keys=[f'SM-V4-{n:03d}' for n in [10,43,76,109,142,175]]
        with tempfile.TemporaryDirectory() as temp:
            root=Path(temp);baseline=root/'baseline.md';out=root/'shots';app=root/'Harbor'
            baseline.write_text('## 截图矩阵表\n'+'\n'.join('| '+' | '.join([
                key+' '+matrix[key]['title'],matrix[key]['trigger'],matrix[key]['baseline_viewport'],matrix[key]['theme'],'prototype/app.js'])+' |' for key in keys))
            app.write_text('mock not launched');app.chmod(0o700);calls=[]
            def render(number,path,**options):
                self.assertEqual(number,42);self.assertNotIn('known_variant',options)
                calls.append((options['app_theme'],options['snippet_state']))
                Image.new('RGB',(1400,900),'white').save(path)
                return {'capture_method':'mock transport; not real UI acceptance'}
            browser=Mock();browser.capture.side_effect=render
            def backend(n,binary,data,path,foreground,**options):return render(n,path,**options)
            argv=['capture.py','all','--baseline',str(baseline),'--out',str(out),'--app',str(app)]
            with patch.object(sys,'argv',argv),patch.object(capture,'PLATFORM','macos'), \
                 patch.object(capture,'Prototype',return_value=browser),patch.object(capture,'capture_mac',side_effect=backend):
                self.assertEqual(capture.main(),0)
            expected=[(theme,phase) for theme in APP_THEMES for phase in SNIPPET_VARIANTS]
            self.assertCountEqual(calls,expected*2)
            manifest=json.loads((out/'manifest.json').read_text())
            for key in keys:
                for target in ['proto','macos']:
                    result=manifest['scenes'][key][target]
                    self.assertEqual(set(result['variants']),set(SNIPPET_VARIANTS))
                    self.assertEqual(result['verification']['status'],'not_run')
                    self.assertEqual(len(result['artifacts']),6)

    def fixture(self,*,press_fails=False):
        rows=[];commands=[];state={'query':'','pressed':False,'hover':False,'bad_body':False,'theme':'harbor-light'}
        def dev(command):
            commands.append(command)
            if command.startswith('ui-click id=appearance-app-theme-'):state['theme']=command.removeprefix('ui-click id=appearance-app-theme-')
            if command.startswith('mkobj snippet|'):
                row=dict(part.split('=',1) for part in command.split('|')[1:]);row['id']='s'+str(len(rows));rows.append(row)
                return 'OK id='+row['id']
            if command.startswith('dialog-fill snip-search '):state['query']=command.split(' ',2)[2]
            if command=='snip-state':return json.dumps([] if state['query'] else [{k:r[k] for k in ['id','title','scope']} for r in rows])
            if command in ['dialogs','toast-state']:return '[]'
            if command.startswith('ui-hover id=snip-card-'):state['hover']=not command.endswith(' --leave')
            if command.startswith('ui-pointer-phase down '):state['pressed']=not press_fails
            if command.startswith(('ui-pointer-phase drag ','ui-pointer-phase up ')):state['pressed']=False
            if command.startswith('ui-info '):
                sel=command.removeprefix('ui-info ')
                if sel.startswith('id=appearance-app-theme-'):return '[{}]'
                if sel=='id=snip-search':return json.dumps([{'text':state['query']}])
                if sel=='class=SnippetsPage':return json.dumps([{'backgroundColor':APP_THEMES[state['theme']][1]}])
                if sel=='class=SnippetCard':return json.dumps([] if state['query'] else [{'id':'snip-card-'+r['id']} for r in rows])
                if sel=='id=snippet-code':return json.dumps([{'text':'bad' if state['bad_body'] else r['body']} for r in rows])
                if sel=='class=HostTagLabel':return json.dumps([{'text':r['scope']} for r in rows])
                if sel.startswith('id=snip-card-'):return json.dumps([{'frame':'{{200,500},{1000,97}}','window':42,
                    'tactileHovered':state['hover'],'tactilePressed':state['pressed']}])
            return 'OK'
        return dev,commands,state

    def wait(self,dev,command,predicate,timeout=6):
        value=dev(command)
        if not predicate(value):raise RuntimeError('State not reached: '+command)
        return value

    def test_native_thirty_states_keep_the_catalog_and_capture_before_cancelling_hold(self):
        for theme in APP_THEMES:
            for phase in SNIPPET_VARIANTS:
                with self.subTest(theme=theme,phase=phase),tempfile.TemporaryDirectory() as temp, \
                     patch.object(native,'wait_state',side_effect=self.wait):
                    dev,commands,state=self.fixture()
                    native.mac_recipe(42,dev,Path(temp),app_theme=theme,snippet_state=phase)
                    self.assertEqual(state['pressed'],phase=='card-active')
                    result=capture.complete_mac_capture(dev,verify_components=True)
                    self.assertEqual(result['capture_state_checks']['pressed'],phase=='card-active')
                    self.assertFalse(state['pressed'])
                    self.assertIn('ui-click id=appearance-app-theme-'+theme,commands)
                    self.assertFalse(any(c.startswith(('snip-send ','type ','ui-click id=snip-card-')) for c in commands))
                    phases=[c for c in commands if c.startswith('ui-pointer-phase ')]
                    self.assertEqual(phases,['ui-pointer-phase down 42 700.0 548.5','ui-pointer-phase drag 42 0 0','ui-pointer-phase up 42 0 0'] if phase=='card-active' else [])

    def test_active_failure_cannot_be_faked_and_late_verification_failure_still_cancels(self):
        with patch.object(native,'wait_state',side_effect=self.wait):
            dev,_,_=self.fixture(press_fails=True)
            with self.assertRaisesRegex(RuntimeError,'State not reached'):
                native.mac_recipe(42,dev,Path('/tmp'),app_theme='harbor-light',snippet_state='card-active')
            dev,commands,state=self.fixture()
            native.mac_recipe(42,dev,Path('/tmp'),app_theme='harbor-light',snippet_state='card-active')
            state['bad_body']=True
            with self.assertRaisesRegex(RuntimeError,'exact fixture text'):dev.finalize_capture()
            self.assertFalse(state['pressed'])
            self.assertIn('ui-pointer-phase drag 42 0 0',commands)
            self.assertIn('ui-pointer-phase up 42 0 0',commands)
        for options in [{'app_theme':'harbor-light','snippet_state':'default'}, {'app_theme':'unknown','snippet_state':'card-active'}]:
            dev=Mock()
            with self.assertRaises(ValueError):native.mac_recipe(42,dev,Path('/tmp'),**options)
            dev.assert_not_called()

    @unittest.skipUnless(shutil.which('node'),'Node is needed for the real prototype recipe function')
    def test_prototype_selects_skin_and_correct_filter_without_sending(self):
        script=r'''
const fs=require('fs'),recipe=eval('('+fs.readFileSync(process.argv[1],'utf8')+')');global.palette=()=>{};
(async()=>{const results=[];
 for(const phase of ['card-hover','card-active','scope-tag','code-block','empty-search']){
  const calls=[];let query='';global.$=()=>({click(){}});global.S={prefs:{}};
  const card={textContent:'Scope fixture tail -f {{path}}',matches:()=>false,querySelector:s=>s==='.sc-title .tag'?{textContent:'分组: prod'}:s==='.sc-code'?{textContent:'tail -f {{path}}'}:null};
  global.document={body:{dataset:{}},querySelectorAll:s=>query?[]:[card,{textContent:'global',querySelector:()=>null},{textContent:'workspace',querySelector:()=>null}]};
  global.A={setPref:(key,value)=>{S.prefs[key]=value;document.body.dataset.appTheme=value;calls.push(['skin',value]);},
   section:name=>calls.push(['section',name]),filt:(key,value)=>{query=value;calls.push(['filter',key,value]);}};
  await recipe({id:42,mode:'mac',appTheme:'forest-night',snippetState:phase,advance:async()=>{}});results.push(calls);
 }
 process.stdout.write(JSON.stringify(results));
})().catch(e=>{console.error(e);process.exit(1)});
'''
        result=subprocess.run([shutil.which('node'),'-e',script,str(HERE/'prototype.js')],capture_output=True,text=True,check=True,timeout=10)
        self.assertEqual(json.loads(result.stdout),[[['skin','forest-night'],['section','snippets'],['filter','snip','???' if phase=='empty-search' else '']] for phase in SNIPPET_VARIANTS])


if __name__=='__main__':unittest.main()
