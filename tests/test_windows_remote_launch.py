"""Exercise the Windows-generated remote command against an isolated local tmux server."""

import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time
import unittest
import uuid


ROOT = Path(__file__).resolve().parents[1]
DOTNET = os.environ.get("RDT_DOTNET") or shutil.which("dotnet")
TMUX = shutil.which("tmux")


@unittest.skipUnless(DOTNET and TMUX and os.name == "posix", "requires .NET SDK and tmux on Linux")
class WindowsRemoteLaunchTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.build_dir = tempfile.TemporaryDirectory(prefix="rdt-windows-launch-")
        cls.addClassCleanup(cls.build_dir.cleanup)
        root = Path(cls.build_dir.name)
        major = int(subprocess.check_output([DOTNET, "--version"], text=True).split(".")[0])
        if major < 8:
            raise unittest.SkipTest("requires .NET SDK 8 or newer")
        source = ROOT / "windows/native/SshTerminalSession.cs"
        project = root / "Launch.csproj"
        project.write_text(
            '<Project Sdk="Microsoft.NET.Sdk"><PropertyGroup><OutputType>Exe</OutputType>'
            f"<TargetFramework>net{major}.0</TargetFramework><ImplicitUsings>enable</ImplicitUsings>"
            '<Nullable>enable</Nullable></PropertyGroup><ItemGroup>'
            f'<Compile Include="{source}" Link="SshTerminalSession.cs" /></ItemGroup></Project>',
            encoding="utf-8",
        )
        (root / "Program.cs").write_text(
            """
            using System.Reflection;
            using RemoteDevTerminal;
            var method = typeof(SshTerminalSession).GetMethod("BuildRemoteCommand", BindingFlags.NonPublic | BindingFlags.Static)!;
            Console.Write(method.Invoke(null, new object[] { args[0], args[1], args[2], bool.Parse(args[3]), "RDT-TEST:" }));
            """,
            encoding="utf-8",
        )
        result = subprocess.run(
            [DOTNET, "build", str(project), "--nologo", "-v:q"],
            text=True, capture_output=True, timeout=90,
        )
        if result.returncode:
            raise RuntimeError(result.stdout + result.stderr)
        cls.launch_dll = root / f"bin/Debug/net{major}.0/Launch.dll"

    def setUp(self):
        temp_dir = tempfile.TemporaryDirectory(prefix="rdt-launch-")
        self.addCleanup(temp_dir.cleanup)
        root = Path(temp_dir.name)
        self.workspace = root / "project's workspace"
        self.workspace.mkdir()
        self.command_log = root / "codex.log"
        self.socket = root / "tmux.sock"
        self.session_id = uuid.uuid4().hex
        self.session_name = "rdt_" + self.session_id[:18]
        self.env = {
            **os.environ, "HOME": str(root), "SHELL": str(root / "login-shell"),
            "TERM": "xterm-256color", "BASH_ENV": str(root / "bash-env"),
            "RDT_TEST_ROOT": str(root), "RDT_REAL_TMUX": TMUX or "",
        }
        self.env.pop("TMUX", None)
        self.env.pop("TMUX_PANE", None)
        (root / "bash-env").write_text('export PATH="$RDT_TEST_ROOT:$PATH"\nset -e\n', encoding="utf-8")
        (root / "tmux.conf").write_text(f'set -g default-shell "{self.env["SHELL"]}"\n', encoding="utf-8")
        scripts = {
            "login-shell": """#!/bin/sh
if [ "$1" = "-l" ] && [ "$2" = "-i" ] && [ "$3" = "-c" ]; then
    exec /bin/bash --noprofile --norc -c "$4"
fi
echo "login shell does not accept the tmux wrapper" >&2
exit 71
""",
            # Use real tmux panes while returning immediately from the final attach.
            "tmux": """#!/bin/sh
if [ "$1" = "attach-session" ]; then
    shift
    set -- has-session "$@"
fi
exec "$RDT_REAL_TMUX" -S "$RDT_TEST_ROOT/tmux.sock" -f "$RDT_TEST_ROOT/tmux.conf" "$@"
""",
            "codex": """#!/bin/sh
printf '%s|%s\\n' "$PWD" "$*" >> "$RDT_TEST_ROOT/codex.log"
if [ -n "$RDT_CAPTURE_CODEX_ID" ]; then
    mkdir -p "$CODEX_HOME/sessions"
    sleep 1
    touch "$CODEX_HOME/sessions/rollout-$RDT_CAPTURE_CODEX_ID.jsonl"
    sleep 2
fi
printf '%s\\n' 'mock Codex startup failure' >&2
exit 42
""",
        }
        for name, text in scripts.items():
            target = root / name
            target.write_text(text, encoding="utf-8")
            target.chmod(0o755)
        self.addCleanup(self.tmux, "kill-server")
        self.mapping = root / ".remote-dev-terminal/agent-sessions" / self.session_id

    def tmux(self, *args):
        return subprocess.run(
            [TMUX, "-S", str(self.socket), *args],
            env=self.env, text=True, capture_output=True, timeout=5,
        )

    def launch(self, *, restore=False):
        command = subprocess.check_output(
            [DOTNET, str(self.launch_dll), self.session_id, str(self.workspace), "codex", str(restore)],
            text=True, timeout=10,
        )
        result = subprocess.run(
            ["/bin/bash", "--noprofile", "--norc", "-c", command],
            env=self.env, text=True, capture_output=True, timeout=10,
        )
        return result

    def wait_for_failed_codex_pane(self):
        deadline = time.monotonic() + 5
        pane = ""
        while time.monotonic() < deadline:
            capture = self.tmux("capture-pane", "-p", "-t", self.session_name + ":0.0")
            pane = capture.stdout or capture.stderr
            if "mock Codex startup failure" in pane and "状态 42" in pane:
                return
            time.sleep(0.05)
        self.fail(f"Codex failure and fallback prompt not visible in the tmux pane: {pane!r}")

    def test_new_pane_runs_codex_and_stays_open_after_failure(self):
        result = self.launch()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("RDT-TEST:T", result.stdout)
        self.wait_for_failed_codex_pane()
        self.assertEqual(self.command_log.read_text().strip(), f"{self.workspace}|")
        self.assertEqual(self.tmux("has-session", "-t", "=" + self.session_name).returncode, 0)

        reconnect = self.launch(restore=True)
        self.assertEqual(reconnect.returncode, 0, reconnect.stderr)
        self.assertEqual(len(self.command_log.read_text().splitlines()), 1)

    def test_new_pane_uses_saved_codex_id_for_resume(self):
        codex_id = str(uuid.uuid4())
        self.mapping.parent.mkdir(parents=True)
        self.mapping.write_text(codex_id, encoding="utf-8")
        result = self.launch()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.wait_for_failed_codex_pane()
        self.assertEqual(self.command_log.read_text().strip(), f"{self.workspace}|resume {codex_id}")

    def test_posix_login_shell_preserves_custom_codex_home_for_session_ids(self):
        root = self.workspace.parent
        shell = root / "login" / "bash"
        shell.parent.mkdir()
        shell.write_text(
            '#!/bin/sh\nexport CODEX_HOME="$RDT_TEST_ROOT/custom-codex"\n'
            'exec "$RDT_TEST_ROOT/login-shell" "$@"\n',
            encoding="utf-8",
        )
        shell.chmod(0o755)
        self.env["SHELL"] = str(shell)
        (root / "tmux.conf").write_text(f'set -g default-shell "{shell}"\n', encoding="utf-8")
        codex_id = str(uuid.uuid4())
        self.env["RDT_CAPTURE_CODEX_ID"] = codex_id
        result = self.launch()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.wait_for_failed_codex_pane()
        self.assertEqual(self.mapping.read_text(), codex_id)

    def test_restore_of_missing_pane_does_not_launch_codex(self):
        result = self.launch(restore=True)
        self.assertEqual(result.returncode, 44)
        self.assertFalse(self.command_log.exists())


if __name__ == "__main__":
    unittest.main()
