"""System-banner capture must use actual OS window IDs and actual placement."""
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

try:
    from PIL import Image
except ImportError:
    Image=None
spec=importlib.util.spec_from_file_location('capture_notification',Path(__file__).resolve().parents[1]/'capture.py')
capture=importlib.util.module_from_spec(spec);spec.loader.exec_module(capture)


@unittest.skipIf(Image is None,'Pillow is needed for native window composition')
class NotificationCaptureTests(unittest.TestCase):
    def capture(self,root,rows):
        def dev(command):
            if command=='ui-windows':return json.dumps([{'class':'MainWindow','visible':True,'number':11}])
            return 'authorized' if command=='notif-auth' else 'actual post'
        def run(args,env):
            if args[0]=='probe':return json.dumps(rows)
            number=int(args[args.index('-l')+1]);window=next(w for w in rows if w['number']==number)
            size=tuple(round(v) for v in window['frame'][2:])
            Image.new('RGB',size,'red' if number==11 else 'blue').save(args[-1])
            return ''
        with patch.object(capture,'ROOT',root),patch.object(capture,'run',side_effect=run),patch.object(capture.time,'monotonic',side_effect=[0,9]):
            capture.capture_native_notification_from_desktop(dev,root/'shot.png',{},Path('probe'))

    def test_banner_uses_real_relative_quartz_coordinates_and_ignores_widgets(self):
        rows=[{'role':'main','number':11,'frame':[100,200,700,400]},
              {'role':'notification','number':22,'frame':[350,215,320,100]},
              {'role':'notification','number':33,'frame':[8,41,180,180]}]
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp);self.capture(root,rows)
            with Image.open(root/'shot.png') as image:
                self.assertEqual(image.size,(700,400))
                self.assertEqual(image.getpixel((260,25)),(0,0,255,255))
                self.assertEqual(image.getpixel((10,10)),(255,0,0,255))

    def test_outside_banner_is_not_repositioned_into_the_window(self):
        rows=[{'role':'main','number':11,'frame':[100,200,700,400]},
              {'role':'notification','number':22,'frame':[1200,215,320,100]}]
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp)
            with self.assertRaisesRegex(capture.Blocked,'outside'):
                self.capture(root,rows)
            self.assertFalse((root/'shot.png').exists())

    def test_desktop_widgets_are_not_accepted_as_notifications(self):
        rows=[{'role':'main','number':11,'frame':[100,200,700,400]},
              {'role':'notification','number':22,'frame':[100,200,180,180]}]
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp)
            with self.assertRaisesRegex(capture.Blocked,'not visible'):
                self.capture(root,rows)
            self.assertFalse((root/'shot.png').exists())


if __name__ == '__main__':
    unittest.main()
