using System.Collections;
using Microsoft.Win32.SafeHandles;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;

namespace RemoteDevTerminal;

internal sealed class SshTerminalSession : IDisposable
{
    internal const int MissingSessionExitCode = 44;
    private const uint HandleFlagInherit = 1;
    private const uint ExtendedStartupInfoPresent = 0x00080000;
    private const uint CreateUnicodeEnvironment = 0x00000400;
    private const uint StartfUseStdHandles = 0x00000100;
    private const int ProcThreadAttributePseudoConsole = 0x00020016;
    private const uint WaitObject0 = 0;
    private const uint WaitInfinite = 0xffffffff;

    private readonly object _writeLock = new();
    private SafeFileHandle? _input;
    private SafeFileHandle? _output;
    private IntPtr _pseudoConsole;
    private IntPtr _process;
    private Task? _reader;
    private volatile bool _disposed;
    private volatile bool _closed;

    public string Id { get; }
    public event Action<byte[]>? DataReceived;
    public event Action<bool>? Ready;
    public event Action<int>? Exited;

    public SshTerminalSession(string id) => Id = id;

    public void Start(string username, string address, int port, string directory, string agent, int columns, int rows, string savedPassword = "", bool restoreOnly = false)
    {
        if (string.IsNullOrWhiteSpace(username) || string.IsNullOrWhiteSpace(address))
            throw new ArgumentException("请填写 SSH 用户名和地址。");
        if (string.IsNullOrWhiteSpace(directory) || !directory.StartsWith("/", StringComparison.Ordinal))
            throw new ArgumentException("远端工作区必须使用绝对路径。");
        if (port is < 1 or > 65535) throw new ArgumentOutOfRangeException(nameof(port));

        var ssh = ResolveSshExecutable();

        SafeFileHandle? childInput = null;
        SafeFileHandle? childOutput = null;
        IntPtr attributeList = IntPtr.Zero;
        try
        {
            var security = new SecurityAttributes { Length = Marshal.SizeOf<SecurityAttributes>(), InheritHandle = true };
            if (!CreatePipe(out childInput, out _input, ref security, 0)) ThrowLastError("创建终端输入通道失败");
            if (!CreatePipe(out _output, out childOutput, ref security, 0)) ThrowLastError("创建终端输出通道失败");
            SetHandleInformation(_input, HandleFlagInherit, 0);
            SetHandleInformation(_output, HandleFlagInherit, 0);

            var size = new Coord { X = ClampShort(columns, 20), Y = ClampShort(rows, 5) };
            var hr = CreatePseudoConsole(size, childInput, childOutput, 0, out _pseudoConsole);
            if (hr < 0) Marshal.ThrowExceptionForHR(hr);

            nuint attributeBytes = 0;
            InitializeProcThreadAttributeList(IntPtr.Zero, 1, 0, ref attributeBytes);
            if (attributeBytes == 0) ThrowLastError("初始化终端进程属性失败");
            attributeList = Marshal.AllocHGlobal((nint)attributeBytes);
            if (!InitializeProcThreadAttributeList(attributeList, 1, 0, ref attributeBytes)) ThrowLastError("初始化终端进程属性失败");
            if (!UpdateProcThreadAttribute(attributeList, 0, (IntPtr)ProcThreadAttributePseudoConsole,
                    _pseudoConsole, (nuint)IntPtr.Size, IntPtr.Zero, IntPtr.Zero))
                ThrowLastError("附加 Windows 伪终端失败");

            var readyMarker = "RDT-READY-" + Guid.NewGuid().ToString("N") + ":";
            var remote = BuildRemoteCommand(Id, directory, agent, restoreOnly, readyMarker);
            var commandLine = string.Join(" ", new[] {
                QuoteArgument(ssh), "-tt", "-o", "ServerAliveInterval=10", "-o", "ServerAliveCountMax=3",
                "-o", "ConnectTimeout=8",
                "-p", port.ToString(), "-l", QuoteArgument(username), "--", QuoteArgument(address), QuoteArgument(remote)
            });
            var startup = new StartupInfoEx
            {
                StartupInfo = new StartupInfo
                {
                    Cb = Marshal.SizeOf<StartupInfoEx>()
                },
                AttributeList = attributeList
            };
            var environment = BuildEnvironmentBlock(savedPassword);
            ProcessInformation processInfo;
            try
            {
                if (!CreateProcess(ssh, new StringBuilder(commandLine), IntPtr.Zero, IntPtr.Zero, false,
                        ExtendedStartupInfoPresent | CreateUnicodeEnvironment, environment, null,
                        ref startup, out processInfo))
                    ThrowLastError("启动 Windows OpenSSH 失败");
            }
            finally { Marshal.FreeHGlobal(environment); }

            _process = processInfo.Process;
            CloseHandle(processInfo.Thread);
            childInput.Dispose(); childInput = null;
            childOutput.Dispose(); childOutput = null;
            _reader = Task.Run(() => ReadLoop(readyMarker));
            _ = Task.Run(MonitorProcess);
        }
        catch
        {
            childInput?.Dispose(); childOutput?.Dispose();
            _input?.Dispose(); _output?.Dispose(); _input = null; _output = null;
            ClosePseudoConsoleHandle();
            throw;
        }
        finally
        {
            if (attributeList != IntPtr.Zero)
            {
                DeleteProcThreadAttributeList(attributeList);
                Marshal.FreeHGlobal(attributeList);
            }
        }
    }

    public void StartLocal(string directory, string agent, int columns, int rows)
    {
        if (string.IsNullOrWhiteSpace(directory) || !Directory.Exists(directory))
            throw new ArgumentException("本机工作区不存在，请编辑工作区路径后重试。");
        if (string.IsNullOrWhiteSpace(agent)) throw new ArgumentException("本机开发者命令为空。");

        var executable = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), "WindowsPowerShell", "v1.0", "powershell.exe");
        if (!File.Exists(executable)) executable = "powershell.exe";
        var readyMarker = "RDT-READY-" + Guid.NewGuid().ToString("N") + ":";
        var escapedDirectory = directory.Replace("'", "''");
        var escapedAgent = agent.Replace("'", "''");
        var script = "$ProgressPreference='SilentlyContinue'; Set-Location -LiteralPath '" + escapedDirectory
            + "'; [Console]::Write('" + readyMarker + "F'); Invoke-Expression '" + escapedAgent + "'";
        var commandLine = string.Join(" ", new[] { QuoteArgument(executable), "-NoLogo", "-NoExit", "-Command", QuoteArgument(script) });

        SafeFileHandle? childInput = null;
        SafeFileHandle? childOutput = null;
        IntPtr attributeList = IntPtr.Zero;
        try
        {
            var security = new SecurityAttributes { Length = Marshal.SizeOf<SecurityAttributes>(), InheritHandle = true };
            if (!CreatePipe(out childInput, out _input, ref security, 0)) ThrowLastError("创建终端输入通道失败");
            if (!CreatePipe(out _output, out childOutput, ref security, 0)) ThrowLastError("创建终端输出通道失败");
            SetHandleInformation(_input, HandleFlagInherit, 0);
            SetHandleInformation(_output, HandleFlagInherit, 0);
            var size = new Coord { X = ClampShort(columns, 20), Y = ClampShort(rows, 5) };
            var hr = CreatePseudoConsole(size, childInput, childOutput, 0, out _pseudoConsole);
            if (hr < 0) Marshal.ThrowExceptionForHR(hr);

            nuint attributeBytes = 0;
            InitializeProcThreadAttributeList(IntPtr.Zero, 1, 0, ref attributeBytes);
            if (attributeBytes == 0) ThrowLastError("初始化终端进程属性失败");
            attributeList = Marshal.AllocHGlobal((nint)attributeBytes);
            if (!InitializeProcThreadAttributeList(attributeList, 1, 0, ref attributeBytes)) ThrowLastError("初始化终端进程属性失败");
            if (!UpdateProcThreadAttribute(attributeList, 0, (IntPtr)ProcThreadAttributePseudoConsole,
                    _pseudoConsole, (nuint)IntPtr.Size, IntPtr.Zero, IntPtr.Zero))
                ThrowLastError("附加 Windows 伪终端失败");

            var startup = new StartupInfoEx
            {
                StartupInfo = new StartupInfo { Cb = Marshal.SizeOf<StartupInfoEx>() },
                AttributeList = attributeList
            };
            ProcessInformation processInfo;
            if (!CreateProcess(executable, new StringBuilder(commandLine), IntPtr.Zero, IntPtr.Zero, false,
                    ExtendedStartupInfoPresent, IntPtr.Zero, directory,
                    ref startup, out processInfo))
                ThrowLastError("启动本机 PowerShell 失败");

            _process = processInfo.Process;
            CloseHandle(processInfo.Thread);
            childInput.Dispose(); childInput = null;
            childOutput.Dispose(); childOutput = null;
            _reader = Task.Run(() => ReadLoop(readyMarker));
            _ = Task.Run(MonitorProcess);
        }
        catch
        {
            childInput?.Dispose(); childOutput?.Dispose();
            _input?.Dispose(); _input = null;
            _output?.Dispose(); _output = null;
            ClosePseudoConsoleHandle();
            throw;
        }
        finally
        {
            if (attributeList != IntPtr.Zero)
            {
                DeleteProcThreadAttributeList(attributeList);
                Marshal.FreeHGlobal(attributeList);
            }
        }
    }

    public void Write(string text) => TryWrite(text);

    internal static string ResolveSshExecutable()
    {
        var bundled = Path.Combine(AppContext.BaseDirectory, "OpenSSH", "ssh.exe");
        var candidates = new[]
        {
            bundled,
            Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), "OpenSSH", "ssh.exe"),
            Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "System32", "OpenSSH", "ssh.exe")
        };
        foreach (var candidate in candidates)
            if (File.Exists(candidate)) return candidate;
        foreach (var directory in (Environment.GetEnvironmentVariable("PATH") ?? "").Split(Path.PathSeparator))
        {
            if (string.IsNullOrWhiteSpace(directory)) continue;
            var candidate = Path.Combine(directory.Trim('"'), "ssh.exe");
            if (File.Exists(candidate)) return candidate;
        }
        throw new FileNotFoundException(
            "找不到 SSH 客户端。请重新安装 Remote Dev Terminal，并确认程序目录内包含 OpenSSH\\ssh.exe。",
            bundled);
    }

    public bool TryWrite(string text)
    {
        var bytes = Encoding.UTF8.GetBytes(text);
        lock (_writeLock)
        {
            if (_disposed || _closed || _input is null || _input.IsInvalid) return false;
            var offset = 0;
            while (offset < bytes.Length)
            {
                var chunk = offset == 0 ? bytes : bytes.AsSpan(offset).ToArray();
                if (!WriteFile(_input, chunk, (uint)chunk.Length, out var written, IntPtr.Zero))
                {
                    var error = Marshal.GetLastWin32Error();
                    if (error is not 6 and not 109) throw new Win32Exception(error, "写入终端失败");
                    return false;
                }
                if (written == 0) return false;
                offset += (int)written;
            }
            return true;
        }
    }

    public void Resize(int columns, int rows)
    {
        var handle = _pseudoConsole;
        if (_disposed || handle == IntPtr.Zero) return;
        var size = new Coord { X = ClampShort(columns, 20), Y = ClampShort(rows, 5) };
        ResizePseudoConsole(handle, size);
    }

    private void ReadLoop(string readyMarker)
    {
        var buffer = new byte[8192];
        var readyPrefix = Encoding.ASCII.GetBytes(readyMarker);
        var pending = Array.Empty<byte>();
        var ready = false;
        while (!_disposed && _output is { IsInvalid: false, IsClosed: false } output)
        {
            try
            {
                if (!ReadFile(output, buffer, (uint)buffer.Length, out var read, IntPtr.Zero) || read == 0) break;
                var chunk = new byte[pending.Length + (int)read];
                pending.CopyTo(chunk, 0);
                Buffer.BlockCopy(buffer, 0, chunk, pending.Length, (int)read);
                pending = Array.Empty<byte>();

                if (!ready)
                {
                    // ConPTY can split the marker across reads. Keep only a trailing partial match.
                    var position = chunk.AsSpan().IndexOf(readyPrefix);
                    if (position >= 0 && position + readyPrefix.Length < chunk.Length)
                    {
                        var mode = chunk[position + readyPrefix.Length];
                        WriteOutput(chunk.AsSpan(0, position));
                        Ready?.Invoke(mode == (byte)'T');
                        ready = true;
                        WriteOutput(chunk.AsSpan(position + readyPrefix.Length + 1));
                        continue;
                    }

                    var suffixLength = Math.Min(readyPrefix.Length, chunk.Length);
                    while (suffixLength > 0 && !chunk.AsSpan(chunk.Length - suffixLength).SequenceEqual(readyPrefix.AsSpan(0, suffixLength)))
                        suffixLength--;
                    pending = chunk.AsSpan(chunk.Length - suffixLength).ToArray();
                    WriteOutput(chunk.AsSpan(0, chunk.Length - suffixLength));
                    continue;
                }

                DataReceived?.Invoke(chunk);
            }
            catch (ObjectDisposedException) { break; }
            catch (Exception) when (_disposed) { break; }
        }
        WriteOutput(pending);
    }

    private void WriteOutput(ReadOnlySpan<byte> output)
    {
        if (!output.IsEmpty) DataReceived?.Invoke(output.ToArray());
    }

    private void MonitorProcess()
    {
        var process = _process;
        if (process == IntPtr.Zero) return;
        WaitForSingleObject(process, WaitInfinite);
        GetExitCodeProcess(process, out var exitCode);
        _closed = true;
        ClosePseudoConsoleHandle();
        try { _reader?.Wait(TimeSpan.FromSeconds(2)); } catch { }
        CloseHandle(process);
        _process = IntPtr.Zero;
        if (!_disposed) Exited?.Invoke(unchecked((int)exitCode));
    }

    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        var process = _process;
        if (process != IntPtr.Zero && WaitForSingleObject(process, 0) != WaitObject0)
            TerminateProcess(process, 1);
        ClosePseudoConsoleHandle();
        _input?.Dispose(); _input = null;
        _output?.Dispose(); _output = null;
    }

    private void ClosePseudoConsoleHandle()
    {
        var handle = Interlocked.Exchange(ref _pseudoConsole, IntPtr.Zero);
        if (handle != IntPtr.Zero) ClosePseudoConsole(handle);
    }

    internal static string BuildCloseRemoteSessionCommand(string id)
    {
        var safeId = new string(id.Where(Uri.IsHexDigit).Take(18).ToArray()).ToLowerInvariant();
        if (safeId.Length < 8) return "";
        var session = "rdt_" + safeId;
        return $"if command -v tmux >/dev/null 2>&1 && tmux has-session -t {session} 2>/dev/null; then " +
               $"for p in $(tmux list-panes -t {session} -F '#{{pane_pid}}' 2>/dev/null); do " +
               $"pkill -TERM -P \"$p\" 2>/dev/null || true; kill -TERM \"$p\" 2>/dev/null || true; " +
               $"done; " +
               $"tmux kill-session -t {session} 2>/dev/null || true; " +
               $"fi";
    }

    private static string WrapAgentCommand(string sessionId, string agent, bool separateLoginShell)
    {
        var text = (agent ?? "").Trim();
        if (text.Length == 0) return "";
        var launchCommand = separateLoginShell ? RunAgentInLoginShell(text) : text;
        var tokens = text.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries);
        var cmdBin = System.IO.Path.GetFileName(tokens[0]);
        var rest = tokens.Skip(1).ToArray();
        var codexSubs = new HashSet<string>(StringComparer.Ordinal) { "resume", "exec", "e", "login", "logout", "mcp", "plugin", "app-server", "remote-control", "completion", "update", "doctor", "sandbox", "debug", "apply", "a", "archive", "delete", "unarchive", "fork", "cloud", "agents" };
        var agySubs = new HashSet<string>(StringComparer.Ordinal) { "acp", "agent", "agents", "changelog", "help", "install", "mcp", "mic-serve", "models", "plugin", "plugins" };

        var resumeId = separateLoginShell ? "$RDT_RESUME_SESSION" : "$_rdt_id";
        string resumeCmd, searchRoots, filePattern, stripSuffix, titleKind;
        if (cmdBin == "codex" && (rest.Length == 0 || !codexSubs.Contains(rest[0])))
        {
            var restArgs = string.Join(" ", rest.Select(ShellQuote));
            resumeCmd = $"{ShellQuote(tokens[0])} resume \"{resumeId}\"" + (restArgs.Length > 0 ? " " + restArgs : "");
            searchRoots = "\"${CODEX_HOME:-$HOME/.codex}/sessions\"";
            filePattern = "'rollout-*.jsonl'";
            stripSuffix = ".jsonl";
            titleKind = "codex";
        }
        else if ((cmdBin == "agy" || cmdBin == "antigravity") && (rest.Length == 0 || (!agySubs.Contains(rest[0]) && !rest.Any(t => t == "-c" || t == "--continue" || t == "--conversation" || t.StartsWith("--conversation=", StringComparison.Ordinal)))))
        {
            var restArgs = string.Join(" ", rest.Select(ShellQuote));
            resumeCmd = $"{ShellQuote(tokens[0])} --conversation \"{resumeId}\"" + (restArgs.Length > 0 ? " " + restArgs : "");
            searchRoots = "\"${AGY_HOME:-$HOME/.gemini/antigravity-cli}/conversations\" \"$HOME/.agy-homes\"";
            filePattern = "'*.db'";
            stripSuffix = ".db";
            titleKind = "agy";
        }
        else
        {
            return launchCommand;
        }

        var launchResume = separateLoginShell
            ? $"RDT_RESUME_SESSION=\"$_rdt_id\" {RunAgentInLoginShell(resumeCmd)}"
            : resumeCmd;
        var sid = new string(sessionId.Where(Uri.IsHexDigit).ToArray()).ToLowerInvariant();
        if (sid.Length == 0) sid = Guid.NewGuid().ToString("N");
        return BuildTitleWatcher() + "\n" +
            $"_rdt_dir=\"$HOME/.remote-dev-terminal/agent-sessions\"; " +
            $"_rdt_f=\"$_rdt_dir/{sid}\"; " +
            $"mkdir -p \"$_rdt_dir\"; " +
            $"_rdt_title_watch {ShellQuote(titleKind)} \"$_rdt_f\" & _rdt_title_watch_pid=$!; trap 'kill \"$_rdt_title_watch_pid\" 2>/dev/null || true' EXIT; " +
            $"if [ -s \"$_rdt_f\" ]; then " +
            $"_rdt_id=$(cat \"$_rdt_f\"); " +
            $"{launchResume}; " +
            $"else " +
            $"_rdt_mark=\"$_rdt_dir/.mark_{sid}\"; : > \"$_rdt_mark\"; " +
            $"(_i=0; while [ $_i -lt 120 ]; do sleep 1; " +
            $"_rdt_n=$(find {searchRoots} -maxdepth 4 -type f -name {filePattern} -newer \"$_rdt_mark\" 2>/dev/null | head -n 1); " +
            $"if [ -n \"$_rdt_n\" ]; then " +
            $"_rdt_id=$(basename \"$_rdt_n\" {stripSuffix} | grep -oE \"[0-9a-f]{{8}}-[0-9a-f]{{4}}-[0-9a-f]{{4}}-[0-9a-f]{{4}}-[0-9a-f]{{12}}\" | tail -n 1); " +
            $"if [ -n \"$_rdt_id\" ]; then printf \"%s\" \"$_rdt_id\" > \"$_rdt_f\"; break; fi; " +
            $"fi; _i=$((_i + 1)); done; rm -f \"$_rdt_mark\") >/dev/null 2>&1 & " +
            $"{launchCommand}; fi";
    }

    private static string RunAgentInLoginShell(string command) =>
        "\"${SHELL:-/bin/bash}\" -l -i -c " + ShellQuote(command);

    private static string BuildTitleWatcher() => $$"""
        _rdt_read_title() {
          python3 - "$1" "$2" <<'RDT_PY' 2>/dev/null
import glob, os, sqlite3, sys
from urllib.parse import quote
kind, wanted = sys.argv[1:3]
def clean(value):
    return " ".join(str(value or "").replace("\x00", " ").split())[:512]
paths = []
if kind == "codex":
    home = os.environ.get("CODEX_HOME") or os.path.expanduser("~/.codex")
    paths = glob.glob(os.path.join(home, "state_*.sqlite"))
    paths += glob.glob(os.path.join(home, "sqlite", "state_*.sqlite"))
    paths += [os.path.join(home, "state.sqlite")]
else:
    home = os.environ.get("AGY_HOME") or os.path.expanduser("~/.gemini/antigravity-cli")
    paths = [os.path.join(home, "conversation_summaries.db")]
for path in sorted(set(paths), key=lambda item: os.path.getmtime(item) if os.path.exists(item) else 0, reverse=True):
    if not os.path.isfile(path):
        continue
    try:
        uri = "file:" + quote(os.path.abspath(path), safe="/") + "?mode=ro"
        db = sqlite3.connect(uri, uri=True, timeout=0.2)
        db.execute("PRAGMA busy_timeout=200")
        table = "threads" if kind == "codex" else "conversation_summaries"
        columns = {row[1] for row in db.execute("PRAGMA table_info(" + table + ")")}
        id_col = next((name for name in (("id", "thread_id") if kind == "codex" else ("conversation_id", "id")) if name in columns), None)
        title_col = next((name for name in (("title", "name") if kind == "codex" else ("title", "conversation_title")) if name in columns), None)
        if id_col and title_col:
            query = "SELECT " + title_col + " FROM " + table + " WHERE lower(replace(" + id_col + ", '-', '')) = lower(replace(?, '-', '')) LIMIT 1"
            row = db.execute(query, (wanted,)).fetchone()
            title = clean(row[0]) if row else ""
            db.close()
            if title:
                print(title, end="")
                break
        else:
            db.close()
    except Exception:
        pass
RDT_PY
        }
        _rdt_title_watch() {
          _rdt_kind="$1"; _rdt_file="$2"; _rdt_last=""
          while :; do
            if [ -s "$_rdt_file" ]; then
              _rdt_id=$(cat "$_rdt_file")
              _rdt_title=$(_rdt_read_title "$_rdt_kind" "$_rdt_id")
              if [ -n "$_rdt_title" ] && [ "$_rdt_title" != "$_rdt_last" ]; then
                _rdt_b64=$(printf "%s" "$_rdt_title" | base64 | tr -d '\r\n')
                if [ -n "$_rdt_b64" ]; then printf '\033]0;RDT_TITLE:%s\007' "$_rdt_b64"; fi
                _rdt_last="$_rdt_title"
              fi
            fi
            sleep 3
          done
        }
""";

    private static string BuildRemoteCommand(string id, string directory, string agent, bool restoreOnly, string readyMarker)
    {
        var safeId = new string(id.Where(Uri.IsHexDigit).Take(18).ToArray()).ToLowerInvariant();
        if (safeId.Length < 8) safeId = Guid.NewGuid().ToString("N").Substring(0, 18);
        var session = "rdt_" + safeId;
        var target = "=" + session;
        var qDirectory = ShellQuote(directory);
        var attach = $"tmux set-option -t {session} mouse on && printf '%s\\n' {ShellQuote(readyMarker + "T")} && exec tmux attach-session -t {target}";
        if (restoreOnly)
        {
            var restore = $"if ! command -v tmux >/dev/null 2>&1; then cd -- {qDirectory} && printf '%s\\n' {ShellQuote(readyMarker + "D")} && printf '%s\\n' RDT_TMUX_MISSING && exec \"${{SHELL:-/bin/bash}}\" -l -i; " +
                          $"elif tmux has-session -t {target} 2>/dev/null; then {attach}; " +
                          $"else exit {MissingSessionExitCode}; fi";
            return EncodeRemoteCommand(restore);
        }
        // tmux starts Bash directly. Bash and zsh can also run the agent wrapper in the login
        // environment, where CODEX_HOME may be defined. Other shells only run the agent itself.
        // Keep the pane shell independent from Codex startup: if the agent command fails before
        // attach completes, tmux must still have a live session to attach to.
        var launch = WrapAgentCommand(id, agent, separateLoginShell: true);
        var launchScript = ($"if ({(launch.Length == 0 ? ":" : launch)}); then code=0; else code=$?; fi; " +
                           "printf '\\n[命令已退出，状态 %s；Shell 仍然可用]\\n' \"$code\"")
            .Replace("\r\n", "\n")
            .Replace('\r', '\n');
        var encodedLaunch = Convert.ToBase64String(Encoding.UTF8.GetBytes(launchScript));
        var launchPath = $"/tmp/{session}_launch.sh";
        var stageLaunch = $"umask 077 && printf '%s' {encodedLaunch} | base64 -d > {ShellQuote(launchPath)}";
        var launchLine = $"bash --noprofile --norc {ShellQuote(launchPath)}";
        var paneTarget = target + ":0.0";
        var create = $"tmux new-session -d -s {session} -c {qDirectory} /bin/bash --noprofile --norc -i";
        var sendLaunch = $"tmux send-keys -l -t {ShellQuote(paneTarget)} {ShellQuote(launchLine)} && " +
                         $"tmux send-keys -t {ShellQuote(paneTarget)} C-m";
        var command = $"if ! command -v tmux >/dev/null 2>&1; then cd -- {qDirectory} && printf '%s\\n' {ShellQuote(readyMarker + "D")} && printf '%s\\n' RDT_TMUX_MISSING && exec \"${{SHELL:-/bin/bash}}\" -l -i; fi; " +
                      $"cd -- {qDirectory} && " +
                      $"_rdt_created=0; " +
                      $"if ! tmux has-session -t {target} 2>/dev/null; then {create} || exit $?; _rdt_created=1; fi; " +
                      $"tmux set-option -t {session} mouse on && " +
                      $"tmux set-window-option -t {target} remain-on-exit on && " +
                      $"if [ \"$_rdt_created\" -eq 1 ]; then {stageLaunch} && {sendLaunch}; fi && " +
                      $"printf '%s\\n' {ShellQuote(readyMarker + "T")} && exec tmux attach-session -t {target}";
        return EncodeRemoteCommand(command);
    }

    private static string EncodeRemoteCommand(string command)
    {
        var encoded = Convert.ToBase64String(Encoding.UTF8.GetBytes(command));
        return "bash -lc " + ShellQuote($"eval \"$(printf '%s' {encoded} | base64 -d)\"");
    }

    private static string ShellQuote(string value) => "'" + value.Replace("'", "'\"'\"'") + "'";

    private static IntPtr BuildEnvironmentBlock(string savedPassword)
    {
        var variables = new SortedDictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        foreach (DictionaryEntry entry in Environment.GetEnvironmentVariables())
            variables[Convert.ToString(entry.Key) ?? ""] = Convert.ToString(entry.Value) ?? "";

        // Never route the SSH client itself through local proxy environment variables.
        foreach (var proxyKey in new[] { "HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "NO_PROXY" })
            variables.Remove(proxyKey);

        // The embedded xterm.js terminal supports this terminfo entry on the remote host.
        variables["TERM"] = "xterm-256color";
        if (!string.IsNullOrEmpty(savedPassword))
        {
            variables["SSH_ASKPASS"] = Process.GetCurrentProcess().MainModule?.FileName ??
                throw new InvalidOperationException("无法定位 Remote Dev Terminal 程序以自动填写 SSH 密码。");
            variables["SSH_ASKPASS_REQUIRE"] = "force";
            variables["DISPLAY"] = "rdt";
            variables["RDT_ASKPASS_PASSWORD"] = savedPassword;
            variables["RDT_ASKPASS_ALLOW_CONFIRM"] = "1";
        }

        var block = string.Join("\0", variables.Select(pair => pair.Key + "=" + pair.Value)) + "\0\0";
        return Marshal.StringToHGlobalUni(block);
    }

    internal static string QuoteArgument(string value)
    {
        if (value.Length > 0 && !value.Any(char.IsWhiteSpace) && value.IndexOf('"') < 0) return value;
        var result = new StringBuilder("\"");
        var slashes = 0;
        foreach (var c in value)
        {
            if (c == '\\') { slashes++; continue; }
            if (c == '"') result.Append('\\', slashes * 2 + 1).Append('"');
            else { result.Append('\\', slashes).Append(c); }
            slashes = 0;
        }
        result.Append('\\', slashes * 2).Append('"');
        return result.ToString();
    }

    private static void ThrowLastError(string message) => throw new Win32Exception(Marshal.GetLastWin32Error(), message);
    private static short ClampShort(int value, int minimum) => (short)Math.Min(short.MaxValue, Math.Max(minimum, value));

    [StructLayout(LayoutKind.Sequential)] private struct Coord { public short X; public short Y; }
    [StructLayout(LayoutKind.Sequential)] private struct SecurityAttributes { public int Length; public IntPtr SecurityDescriptor; [MarshalAs(UnmanagedType.Bool)] public bool InheritHandle; }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct StartupInfo
    {
        public int Cb; public string? Reserved; public string? Desktop; public string? Title;
        public int X; public int Y; public int XSize; public int YSize; public int XCountChars; public int YCountChars;
        public int FillAttribute; public uint Flags; public short ShowWindow; public short Reserved2; public IntPtr Reserved2Pointer;
        public IntPtr StdInput; public IntPtr StdOutput; public IntPtr StdError;
    }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] private struct StartupInfoEx { public StartupInfo StartupInfo; public IntPtr AttributeList; }
    [StructLayout(LayoutKind.Sequential)] private struct ProcessInformation { public IntPtr Process; public IntPtr Thread; public uint ProcessId; public uint ThreadId; }

    [DllImport("kernel32.dll", SetLastError = true)] private static extern bool CreatePipe(out SafeFileHandle readPipe, out SafeFileHandle writePipe, ref SecurityAttributes attributes, int size);
    [DllImport("kernel32.dll", SetLastError = true)] private static extern bool SetHandleInformation(SafeFileHandle handle, uint mask, uint flags);
    [DllImport("kernel32.dll", SetLastError = true)] private static extern int CreatePseudoConsole(Coord size, SafeFileHandle input, SafeFileHandle output, uint flags, out IntPtr pseudoConsole);
    [DllImport("kernel32.dll")] private static extern void ClosePseudoConsole(IntPtr pseudoConsole);
    [DllImport("kernel32.dll", SetLastError = true)] private static extern int ResizePseudoConsole(IntPtr pseudoConsole, Coord size);
    [DllImport("kernel32.dll", SetLastError = true)] private static extern bool InitializeProcThreadAttributeList(IntPtr attributeList, int attributeCount, uint flags, ref nuint size);
    [DllImport("kernel32.dll", SetLastError = true)] private static extern bool UpdateProcThreadAttribute(IntPtr attributeList, uint flags, IntPtr attribute, IntPtr value, nuint size, IntPtr previousValue, IntPtr returnSize);
    [DllImport("kernel32.dll")] private static extern void DeleteProcThreadAttributeList(IntPtr attributeList);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true, EntryPoint = "CreateProcessW")]
    private static extern bool CreateProcess(string applicationName, StringBuilder commandLine, IntPtr processAttributes, IntPtr threadAttributes, bool inheritHandles, uint creationFlags, IntPtr environment, string? currentDirectory, ref StartupInfoEx startupInfo, out ProcessInformation processInformation);
    [DllImport("kernel32.dll", SetLastError = true)] private static extern bool ReadFile(SafeFileHandle file, byte[] buffer, uint bytesToRead, out uint bytesRead, IntPtr overlapped);
    [DllImport("kernel32.dll", SetLastError = true)] private static extern bool WriteFile(SafeFileHandle file, byte[] buffer, uint bytesToWrite, out uint bytesWritten, IntPtr overlapped);
    [DllImport("kernel32.dll", SetLastError = true)] private static extern uint WaitForSingleObject(IntPtr handle, uint milliseconds);
    [DllImport("kernel32.dll", SetLastError = true)] private static extern bool GetExitCodeProcess(IntPtr process, out uint exitCode);
    [DllImport("kernel32.dll", SetLastError = true)] private static extern bool TerminateProcess(IntPtr process, uint exitCode);
    [DllImport("kernel32.dll")] private static extern bool CloseHandle(IntPtr handle);
}
