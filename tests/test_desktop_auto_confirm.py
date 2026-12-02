import importlib.util
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]


def load_core(platform):
    spec = importlib.util.spec_from_file_location('auto_enter_' + platform, ROOT / platform / 'core.py')
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class DesktopAutoConfirmTest(unittest.TestCase):
    def test_prompt_detection_and_negative_selections(self):
        for platform in ('omarchy', 'ubuntu'):
            with self.subTest(platform=platform):
                detect = load_core(platform).auto_enter_signature
                for text in (
                    'Do you want to proceed? [Y/n]',
                    'Continue? [Yes/no]:',
                    'Press enter to continue',
                    '按回车继续',
                    '│ Would you like to run this command? │\n│ ❯ 1. Yes, proceed │\n│   2. No │',
                    'Permission required\n● 1. Allow once\n○ 2. No',
                ):
                    self.assertIsNotNone(detect(text), text)
                for text in (
                    'Continue? [y/N]', 'Continue? [y/n]',
                    'Would you like to run this command?\n❯ No, cancel\nPress enter to confirm',
                    'build finished',
                    'Would you like to run this command?\n❯ No\n  Yes',
                ):
                    self.assertIsNone(detect(text), text)

    def test_each_prompt_is_delayed_once_and_manual_action_cancels(self):
        for platform in ('omarchy', 'ubuntu'):
            with self.subTest(platform=platform):
                controller = load_core(platform).AutoEnterController()
                self.assertFalse(controller.observe('first', 0, 3))
                self.assertFalse(controller.observe('first', 2.99, 3))
                self.assertTrue(controller.observe('first', 3, 3))
                self.assertFalse(controller.observe('first', 10, 3))
                self.assertFalse(controller.observe('second', 10, 3))
                self.assertFalse(controller.observe('second', 12.9, 3))
                self.assertTrue(controller.observe('second', 13, 3))
                self.assertFalse(controller.observe(None, 14, 3))
                self.assertFalse(controller.observe('first', 15, 3))
                controller.cancel('first')
                self.assertFalse(controller.observe('first', 20, 3))
                self.assertFalse(controller.observe('first', 21, 3, enabled=False))
                self.assertFalse(controller.observe('first', 22, 3))
                self.assertTrue(controller.observe('first', 25, 3))

    def test_auto_enter_subsecond_delay_support(self):
        for platform in ('omarchy', 'ubuntu'):
            with self.subTest(platform=platform):
                controller = load_core(platform).AutoEnterController()
                # 500ms delay (0.5s)
                self.assertFalse(controller.observe('test_sub', 0.0, 0.5))
                self.assertFalse(controller.observe('test_sub', 0.49, 0.5))
                self.assertTrue(controller.observe('test_sub', 0.5, 0.5))

    def test_app_auto_enter_delay_default_and_migration(self):
        try:
            spec = importlib.util.spec_from_file_location("app_mod", ROOT / "ubuntu" / "remote-dev-terminal.py")
            app_mod = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(app_mod)
        except (ImportError, ValueError):
            return
        if not app_mod.Gtk.init_check([])[0]:
            return
        from unittest.mock import patch
        # Default value is 1000ms
        with patch.object(app_mod, "load_config", return_value={"hosts": [], "agents": []}):
            app = app_mod.App()
            self.assertEqual(app.delay.get_value_as_int(), 1000)
            app.destroy()

        # Legacy seconds <= 30 is migrated by * 1000
        with patch.object(app_mod, "load_config", return_value={"hosts": [], "agents": [], "auto_enter_delay": 3}):
            app = app_mod.App()
            self.assertEqual(app.delay.get_value_as_int(), 3000)
            app.destroy()

    def test_prompt_change_restarts_countdown_and_sessions_are_independent(self):
        for platform in ('omarchy', 'ubuntu'):
            core = load_core(platform)
            a, b = core.AutoEnterController(), core.AutoEnterController()
            self.assertFalse(a.observe('A', 0, 3))
            self.assertFalse(b.observe('B', 1, 3))
            self.assertFalse(a.observe('C', 2.9, 3))
            self.assertFalse(a.observe('C', 3, 3))
            self.assertTrue(b.observe('B', 4, 3))
            self.assertTrue(a.observe('C', 5.9, 3))

    def test_vte_visible_screen_is_detected(self):
        try:
            import gi
            gi.require_version('Gtk', '3.0')
            gi.require_version('Vte', '2.91')
            from gi.repository import Gtk, Vte, GLib
        except (ImportError, ValueError):
            self.skipTest('GTK/VTE not installed')
        if not Gtk.init_check([])[0]:
            self.skipTest('GTK display not available')
        window = Gtk.Window()
        terminal = Vte.Terminal()
        window.add(terminal)
        window.show_all()
        terminal.feed('│ Would you like to run this command? │\r\n│ ❯ 1. Yes, proceed │\r\n│ 2. No │'.encode())
        loop = GLib.MainLoop()
        GLib.timeout_add(100, lambda: (loop.quit(), False)[1])
        loop.run()
        screen = terminal.get_text_format(Vte.Format.TEXT)
        for platform in ('omarchy', 'ubuntu'):
            self.assertIsNotNone(load_core(platform).auto_enter_signature(screen))
        window.destroy()

    def test_local_shell_spawn_marks_terminal_connected_for_auto_enter(self):
        for platform in ("ubuntu", "omarchy"):
            source = (ROOT / platform / "remote-dev-terminal.py").read_text(encoding="utf-8")
            self.assertRegex(
                source,
                r'if host\.get\("is_local"\):\s+state\["connected"\] = True\s+'
                r'state\["connected_at"\] = time\.monotonic\(\)',
            )

    def test_long_confirmation_requests_are_detected(self):
        long_diff = "\n".join(f"  + line {i}" for i in range(60))
        very_long_command = "\n".join(f"  argument {i}: --value {i}" for i in range(300))
        long_footer = "\n".join(f"  option/hint line {i}" for i in range(25))
        cases = (
            f"Would you like to run this command?\n{long_diff}\n❯ 1. Yes, proceed\n  2. No",
            f"Would you like to run the following command?\n{very_long_command}\n❯ 1. Yes, proceed\n  2. No",
            f"Do you want to make this edit?\n❯ 1. Yes\n  2. Yes, allow all\n{long_footer}",
            f"{long_diff}\n❯ 1. Yes, proceed\n  2. No",
            f"Continue with deployment? [Y/n]\n{long_footer[:200]}",
        )
        for platform in ('omarchy', 'ubuntu'):
            with self.subTest(platform=platform):
                detect = load_core(platform).auto_enter_signature
                for text in cases:
                    self.assertIsNotNone(detect(text), text[:80])
                self.assertTrue(load_core(platform).confirmation_pending(cases[1]))

    def test_wrapped_approval_is_a_fallback_for_the_visible_selected_choice(self):
        body = "\n".join(f"  $ command argument {i}" for i in range(100))
        approval = (
            "› 1.\n"
            "  Yes, grant these\n"
            "  permissions for this turn (y)\n"
            "  2. Yes, and don't ask again\n"
            "  3. No, cancel\n"
            "Press enter to\n"
            "confirm or esc to cancel"
        )
        for platform in ("omarchy", "ubuntu"):
            with self.subTest(platform=platform):
                core = load_core(platform)
                prompt = body + "\n" + approval
                self.assertIsNone(core._classic_auto_enter_signature(prompt.splitlines()))
                signature = core.auto_enter_signature(prompt)
                self.assertIn("Yes, grant these permissions for this turn (y)", signature)
                self.assertEqual(core.auto_enter_signature("Preparing...\n" + prompt), signature)
                for rejected in (
                    approval.replace("  Yes, grant these\n  permissions for this turn (y)", "  No, cancel"),
                    approval.replace("  permissions for this turn (y)", "  permissions for this session"),
                    approval.replace("› 1.", "  1."),
                    approval.split("Press enter to")[0],
                    approval + "\nContinue? [y/N]",
                ):
                    self.assertIsNone(core.auto_enter_signature(body + "\n" + rejected))

    def test_pending_status_includes_a_selected_rejection_without_approving_it(self):
        prompt = "Would you like to run this command?\n  1. Yes\n› 2. No"
        for platform in ("omarchy", "ubuntu"):
            with self.subTest(platform=platform):
                core = load_core(platform)
                self.assertTrue(core.confirmation_pending(prompt))
                self.assertIsNone(core.auto_enter_signature(prompt))
                self.assertTrue(core.confirmation_pending("Continue? [y/N]"))
                self.assertFalse(core.confirmation_pending("Command completed"))


if __name__ == '__main__':
    unittest.main()
