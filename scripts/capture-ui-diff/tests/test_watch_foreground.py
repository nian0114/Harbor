"""DND assertions require real foreground conditions throughout task waiting."""
import importlib.util
import json
from pathlib import Path
import unittest
from unittest.mock import patch

spec=importlib.util.spec_from_file_location('watch_capture',Path(__file__).resolve().parents[1]/'watch_extras.py')
watch=importlib.util.module_from_spec(spec);spec.loader.exec_module(watch)


class WatchForegroundTests(unittest.TestCase):
    def test_notification_wait_records_actual_foreground_samples(self):
        commands=[];counts=iter([0,1])
        def dev(command):
            commands.append(command)
            if command=='ui-focus-info':return json.dumps({'appActive':True,'keyWindow':True})
            if command=='notifs':return json.dumps([{}]*next(counts))
            return 'OK'
        samples=[]
        with patch.object(watch.time,'sleep'):
            watch.wait_foreground_notice(dev,0,samples)
        self.assertEqual(len(samples),2)
        self.assertEqual(commands.count('activate'),2)

    def test_notification_does_not_pass_if_the_foreground_condition_failed(self):
        def dev(command):
            if command=='ui-focus-info':return json.dumps({'appActive':False,'keyWindow':True})
            if command=='notifs':self.fail('No DND acceptance after a failed focus condition')
            return 'OK'
        with self.assertRaisesRegex(RuntimeError,'foreground/key condition'):
            watch.wait_foreground_notice(dev,0,[])


if __name__ == '__main__':
    unittest.main()
