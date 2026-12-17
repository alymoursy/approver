"""Exercise the engine with synthetic windows and no personal settings."""

import os
import tempfile
import unittest
from types import SimpleNamespace
from unittest.mock import patch

with tempfile.TemporaryDirectory() as home, patch.dict(os.environ, {"HOME": home}, clear=True):
    import approver


class ScopeTests(unittest.TestCase):
    def test_all_apps_excludes_messengers_and_approver(self):
        scope = {"all": True}
        for bundle in approver.MESSAGING | approver.SKIP:
            with self.subTest(bundle=bundle):
                self.assertIsNone(approver.thread_words(scope, bundle, "Example"))

    def test_explicit_off_overrides_default(self):
        scope = {"apps": {"test.terminal": {"on": False}}}
        self.assertIsNone(approver.thread_words(scope, "test.terminal", "Terminal"))

    def test_thread_names_are_trimmed_and_case_insensitive(self):
        scope = {"apps": {"test.app": {"on": True, "threads": ["  Review ", ""]}}}
        self.assertEqual(approver.thread_words(scope, "test.app", "Example"), ["review"])


class ActionTests(unittest.TestCase):
    def setUp(self):
        self.window = {"pid": 42, "window_id": 3, "app_name": "Example", "threads": []}
        self.typed = set()
        self.cua = self.enterContext(patch.object(approver, "cua", return_value={}))
        self.front = self.enterContext(patch.object(approver, "front_window", return_value=9))
        self.enterContext(patch.object(approver, "title_of", return_value="Review"))

    def run_action(self, action, mode="approve", **kwargs):
        block = SimpleNamespace(name=action, input={"pid": 42, "window_id": 3, **kwargs})
        _, failed = approver.run_tool(block, [self.window], {}, self.typed, mode)
        return failed

    def test_ignores_unknown_windows(self):
        self.assertTrue(self.run_action("click", window_id=99))
        self.cua.assert_not_called()

    def test_blocks_input_in_active_window(self):
        self.front.return_value = 3
        self.assertTrue(self.run_action("type_text", text=approver.YES))
        self.assertTrue(self.run_action("press_key", key="return"))
        self.cua.assert_not_called()

    def test_respects_thread_filter(self):
        self.window["threads"] = ["other"]
        self.assertTrue(self.run_action("click", x=10, y=20))
        self.cua.assert_not_called()

    def test_deny_cannot_send_approval(self):
        self.assertTrue(self.run_action("type_text", mode="deny", text=approver.YES))
        self.cua.assert_not_called()

    def test_only_one_reply_per_round_in_background(self):
        self.assertFalse(self.run_action("type_text", text=approver.YES))
        self.assertTrue(self.run_action("type_text", text=approver.YES))
        self.cua.assert_called_once()
        self.assertEqual(self.cua.call_args.args[1]["delivery_mode"], "background")
