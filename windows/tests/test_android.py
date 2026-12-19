import subprocess
import unittest
from unittest.mock import patch

from anyway.android import AndroidBridge, connected_devices, RECEIVER, ACTION, SERVICE
from anyway.core import Coordinate


class AndroidBridgeTests(unittest.TestCase):
    @patch("anyway.android.shutil.which", return_value="adb")
    @patch("anyway.android.subprocess.run")
    def test_discovery_excludes_unauthorized(self, run, _which):
        run.return_value = subprocess.CompletedProcess([], 0,
            "List of devices attached\nABC123 device product:x\nOFFLINE offline\nNOPE unauthorized\n", "")
        self.assertEqual(connected_devices(), ["ABC123"])
        self.assertEqual(run.call_args.args[0], ["adb", "devices", "-l"])

    @patch("anyway.android.shutil.which", return_value="adb")
    @patch("anyway.android.subprocess.run")
    def test_set_and_clear_require_receiver_success(self, run, _which):
        success = subprocess.CompletedProcess([], 0,
            'Broadcasting: Intent {...}\nBroadcast completed: result=200, data="OK"\n', "")
        unavailable = subprocess.CompletedProcess([], 0, "", "Could not find provider: com.anyway.windows.mock.commands")
        run.side_effect = [unavailable, success, unavailable, success]
        bridge = AndroidBridge()
        bridge.set("ABC123", Coordinate(39.9042, 116.4074))
        args = run.call_args.args[0]
        self.assertEqual(args[:5], ["adb", "-s", "ABC123", "shell", "am"])
        self.assertIn(RECEIVER, args)
        self.assertIn(ACTION, args)
        self.assertIn("39.90420000", args)
        self.assertIn("116.40740000", args)
        bridge.clear("ABC123")
        self.assertIn("clear", run.call_args.args[0])

    @patch("anyway.android.time.sleep")
    @patch("anyway.android.shutil.which", return_value="adb")
    @patch("anyway.android.subprocess.run")
    def test_set_retries_after_starting_the_companion_service(self, run, _which, _sleep):
        pending = subprocess.CompletedProcess([], 0, "Result: Bundle[{code=409}]\n", "")
        success = subprocess.CompletedProcess([], 0, "Result: Bundle[{code=200}]\n", "")
        run.side_effect = [pending, subprocess.CompletedProcess([], 0, "", ""), pending, success, success]
        bridge = AndroidBridge()
        bridge.set("ABC123", Coordinate(39.9042, 116.4074))
        bridge.set("ABC123", Coordinate(39.9, 116.4))
        commands = [call.args[0] for call in run.call_args_list]
        self.assertEqual(commands[0][4:6], ["content", "call"])
        self.assertIn("latitude:s:39.90420000", commands[0])
        self.assertEqual(commands[1][4:], ["am", "start-foreground-service", "-n", SERVICE])
        self.assertEqual(commands[0], commands[2])
        self.assertEqual(commands[0], commands[3])
        self.assertIn("latitude:s:39.90000000", commands[4])

    @patch("anyway.android.shutil.which", return_value="adb")
    @patch("anyway.android.subprocess.run")
    def test_missing_companion_is_not_reported_as_success(self, run, _which):
        run.side_effect = [
            subprocess.CompletedProcess([], 0, "", "Could not find provider: com.anyway.windows.mock.commands"),
            subprocess.CompletedProcess([], 0, "Broadcast completed: result=0\n", ""),
        ]
        with self.assertRaisesRegex(RuntimeError, "Android (定位失败|location failed)"):
            AndroidBridge().set("ABC123", Coordinate(0, 0))

    @patch("anyway.android.shutil.which", return_value="adb")
    @patch("anyway.android.subprocess.run")
    def test_close_clears_active_device(self, run, _which):
        run.return_value = subprocess.CompletedProcess([], 0, "Result: Bundle[{code=200}]\n", "")
        bridge = AndroidBridge()
        bridge.set("ABC123", Coordinate(0, 0))
        bridge.close()
        self.assertIn("clear", run.call_args.args[0])


if __name__ == "__main__":
    unittest.main()
