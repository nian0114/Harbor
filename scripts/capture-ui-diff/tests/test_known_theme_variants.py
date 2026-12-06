"""Every Known skin row requires five separate images; partial capture stays blocked."""
import io
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import Mock, patch

HERE = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(HERE))
import capture
import native
from variant_capture import APP_THEMES, KNOWN_VARIANTS, capture_variants
try:
    from PIL import Image
except ImportError:
    Image = None


class KnownThemeVariantTests(unittest.TestCase):
    def test_contracts_and_transport_require_all_five_states_for_each_skin(self):
        matrix = capture.read_matrix(HERE.parents[1]/'docs/dev/ui-baseline.md')
        browser = capture.Prototype.__new__(capture.Prototype)
        browser.mode='mac'; browser.process=Mock(stdin=io.StringIO());browser.receive=Mock(return_value={'ok':True})
        for number, theme in zip([11,44,77,110,143,176],APP_THEMES):
            key=f'SM-V4-{number:03d}'
            self.assertEqual(capture.recipe_number(key,matrix[key],'macos'),136)
            self.assertEqual(capture.recipe_parameters(key),{'app_theme':theme})
            result=capture.planned_result(key,'macos',matrix[key])
            self.assertTrue(result['reason'].startswith('not_attempted:'))
            self.assertEqual(result['recipe_binding']['required_variants'],list(KNOWN_VARIANTS))
            self.assertIn('recipe_platform_unverified:',capture.planned_result(key,'linux',matrix[key])['reason'])
            for phase in KNOWN_VARIANTS:
                browser.capture(136,Path('/tmp/not-created.png'),app_theme=theme,known_variant=phase)
        rows=[json.loads(line) for line in browser.process.stdin.getvalue().splitlines()]
        self.assertEqual([(row['appTheme'],row['knownVariant']) for row in rows],[(t,p) for t in APP_THEMES for p in KNOWN_VARIANTS])

    @unittest.skipIf(Image is None,'Pillow is needed for valid transport fixtures')
    def test_compound_failure_never_publishes_primary_but_retains_valid_child_evidence(self):
        with tempfile.TemporaryDirectory() as temp:
            output=Path(temp)/'macos/SM-V4-011.png';output.parent.mkdir()
            Image.new('RGB',(1400,900),'magenta').save(output)
            stale=output.with_name('SM-V4-011--old.png');stale.write_bytes(b'obsolete attempt')
            seen=[]
            def render(key,path,data,*,variant):
                seen.append(variant)
                if variant=='row-hover':raise capture.Blocked('native row not available')
                Image.new('RGB',(1400,900),'white').save(path)
                return {'capture_method':'mock PNG; not real UI evidence'}
            result=capture_variants('SM-V4-011',output,KNOWN_VARIANTS,capture.capture_one,render)
            self.assertEqual(seen,list(KNOWN_VARIANTS))
            self.assertEqual(result['status'],'blocked');self.assertIn('row-hover',result['reason'])
            self.assertFalse(output.exists());self.assertFalse(stale.exists())
            self.assertEqual(sum(r['status']=='captured' for r in result['variants'].values()),4)
            self.assertEqual(len(result['artifacts']),4)
            self.assertEqual(result['variants']['row-hover']['status'],'blocked')

    @unittest.skipIf(Image is None,'Pillow is needed for valid transport fixtures')
    def test_dispatch_writes_thirty_distinct_states_and_archives_every_child_before_failed_recapture(self):
        with tempfile.TemporaryDirectory() as temp:
            root=Path(temp);baseline=root/'baseline.md';out=root/'shots';app=root/'Harbor'
            keys=[f'SM-V4-{n:03d}' for n in [11,44,77,110,143,176]]
            baseline.write_text('## 截图矩阵表\n'+'\n'.join('| '+' | '.join([
                key+' '+capture.SCENE_BINDINGS[key]['title'],capture.SCENE_BINDINGS[key]['trigger'],
                capture.SCENE_BINDINGS[key]['baseline_viewport'],capture.SCENE_BINDINGS[key]['theme'],'prototype/app.js'])+' |' for key in keys))
            app.write_text('mock never launched');app.chmod(0o700)
            calls=[];fail=False
            def render(number,path,**options):
                self.assertEqual(number,136);self.assertIn(options['app_theme'],APP_THEMES)
                phase=options['known_variant'];self.assertIn(phase,KNOWN_VARIANTS)
                calls.append((options['app_theme'],phase))
                if fail and phase=='detail':raise capture.Blocked('detail hook unavailable')
                color=('red','green','blue','yellow','white')[KNOWN_VARIANTS.index(phase)]
                Image.new('RGB',(1400,900),color).save(path)
                if phase=='detail':Image.new('RGB',(520,420),'gray').save(str(path)+'.sheet.png')
                return {'capture_method':'mock transport; no GUI acceptance'}
            def backend(number,binary,data,path,foreground,**options):return render(number,path,**options)
            browser=Mock();browser.capture.side_effect=render
            argv=['capture.py','all','--baseline',str(baseline),'--out',str(out),'--app',str(app)]
            with patch.object(sys,'argv',argv),patch.object(capture,'PLATFORM','macos'), \
                 patch.object(capture,'Prototype',return_value=browser),patch.object(capture,'capture_mac',side_effect=backend):
                self.assertEqual(capture.main(),0)
                manifest=json.loads((out/'manifest.json').read_text())
                self.assertEqual(len(calls),60)
                for key in keys:
                    for target in ['proto','macos']:
                        result=manifest['scenes'][key][target]
                        self.assertEqual(result['status'],'captured')
                        self.assertEqual(set(result['variants']),set(KNOWN_VARIANTS))
                        self.assertEqual(len(result['artifacts']),7) # primary +5 states +detail sheet
                        self.assertEqual(result['verification']['status'],'not_run')
                        with Image.open(out/target/(key+'.png')) as image:self.assertEqual(image.getpixel((0,0)),(255,0,0))
                fail=True;sys.argv.append(keys[0])
                self.assertEqual(capture.main(),1)
            latest=json.loads((out/'manifest.json').read_text());archive=out/latest['previous_attempt_archive']
            for target in ['proto','macos']:
                self.assertEqual(latest['scenes'][keys[0]][target]['status'],'blocked')
                self.assertFalse((out/target/(keys[0]+'.png')).exists())
                for suffix in ['.png','--grid.png','--card-hover.png','--list.png','--row-hover.png','--detail.png','--detail.png.sheet.png']:
                    self.assertTrue((archive/target/(keys[0]+suffix)).is_file(),suffix)

    def test_invalid_variant_names_are_rejected_before_deleting_old_evidence(self):
        output=Mock()
        for variants in [[],['grid','grid'],['../outside']]:
            with self.assertRaises(ValueError):capture_variants('SM-V4-011',output,variants,Mock(),Mock())
        output.unlink.assert_not_called()

    def fixture(self):
        rows=[];commands=[];state={'theme':None,'list':False,'detail':False,'hover':False,'missing':False}
        def dev(command):
            commands.append(command)
            if command.startswith('ui-click id=appearance-app-theme-'):state['theme']=command.removeprefix('ui-click id=appearance-app-theme-')
            if command.startswith('known-import '):
                source=Path(command.partition(' ')[2])
                rows.extend({'id':str(i),'host':line.split()[0]} for i,line in enumerate(source.read_text().splitlines()))
            if command=='known-state':return json.dumps(rows)
            if command=='toast-state':return '[]'
            if command=='dialogs':return json.dumps([{'kind':'known-detail'}] if state['detail'] else [])
            if command=='ui-click id=known-view-toggle':state['list']=not state['list']
            if command.startswith('ui-click id=known-card-'):state['detail']=True
            if command.startswith('ui-hover id=known-card-'):state['hover']=not command.endswith(' --leave')
            if command.startswith('ui-info '):
                selector=command.removeprefix('ui-info ')
                if selector=='class=KnownPage':return json.dumps([] if state['missing'] else [{'backgroundColor':APP_THEMES[state['theme']][1]}])
                if selector.startswith('id=appearance-app-theme-'):return '[{}]'
                if selector=='class=KnownHostCard':return json.dumps([] if state['list'] else rows)
                if selector=='id=known-table':return '[{}]' if state['list'] else '[]'
                if selector=='class=KnownHostTableRowView':return '[{},{},{},{}]' if state['list'] else '[]'
                if selector.startswith('id=known-delete-'):return json.dumps([{'alpha':1 if state['hover'] else 0}])
            return 'OK'
        return dev,commands,state

    def wait(self,dev,command,predicate,timeout=6):
        value=dev(command)
        if not predicate(value):raise RuntimeError('State not reached: '+command)
        return value

    def test_native_selects_thirty_requested_states_and_records_color_deviations_without_hiding_images(self):
        for theme in APP_THEMES:
            for phase in KNOWN_VARIANTS:
                with self.subTest(theme=theme,phase=phase),tempfile.TemporaryDirectory() as temp, \
                     patch.object(native,'wait_state',side_effect=self.wait),patch('known_extras.time.sleep'):
                    dev,commands,state=self.fixture()
                    native.mac_recipe(136,dev,Path(temp),app_theme=theme,known_variant=phase)
                    self.assertEqual(commands[0],'select-sidebar 7')
                    self.assertIn('ui-click id=appearance-app-theme-'+theme,commands)
                    result=dev.finalize_capture()['capture_state_checks']
                    self.assertEqual(result['known_variant'],phase);self.assertEqual(result['app_theme'],theme)
                    self.assertEqual('ui-hover class=KnownHostTableRowView' in commands,phase=='row-hover')
                    state['theme']='forest-night' if theme!='forest-night' else 'harbor-light'
                    deviated=dev.finalize_capture()['capture_state_checks']
                    self.assertFalse(deviated['content_color_matches_reference'])
                    state['missing']=True
                    with self.assertRaisesRegex(RuntimeError,'page is missing'):dev.finalize_capture()

    def test_native_rejects_invalid_or_unpaired_theme_state_before_any_action(self):
        for number,options in [(140,{'app_theme':'harbor-light','known_variant':'grid'}),
                               (136,{'app_theme':'harbor-light'}),(136,{'app_theme':'unknown','known_variant':'grid'})]:
            dev=Mock()
            with self.assertRaises(ValueError):native.mac_recipe(number,dev,Path('/tmp'),**options)
            dev.assert_not_called()

    @unittest.skipUnless(shutil.which('node'),'Node is needed for the actual prototype recipe')
    def test_prototype_applies_skin_before_opening_each_requested_surface(self):
        script=r'''
const fs=require('fs'),recipe=eval('('+fs.readFileSync(process.argv[1],'utf8')+')');global.palette=()=>{};
(async()=>{const results=[];
 for(const phase of ['grid','card-hover','list','row-hover','detail']){
  const calls=[];global.$=()=>({click(){}});global.S={prefs:{}};global.document={body:{dataset:{}}};
  global.A={setPref:(key,value)=>{S.prefs[key]=value;document.body.dataset.appTheme=value;calls.push(['skin',value]);},
   section:name=>calls.push(['section',name]),knownViewToggle:()=>calls.push(['list']),knownDetail:id=>calls.push(['detail',id])};
  await recipe({id:136,mode:'mac',appTheme:'midnight-slate',knownVariant:phase,advance:async()=>{}});results.push(calls);
 }
 process.stdout.write(JSON.stringify(results));
})().catch(e=>{console.error(e);process.exit(1)});
'''
        result=subprocess.run([shutil.which('node'),'-e',script,str(HERE/'prototype.js')],capture_output=True,text=True,check=True,timeout=10)
        base=[['skin','midnight-slate'],['section','known']]
        self.assertEqual(json.loads(result.stdout),[base,base,base+[['list']],base+[['list']],base+[['detail','n3']]])


if __name__=='__main__':unittest.main()
