using Microsoft.Web.WebView2.Core;
using Microsoft.Win32;
using System.IO;
using System.Diagnostics;
using System.Net;
using System.Net.NetworkInformation;
using System.Text;
using System.Text.RegularExpressions;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Net.Sockets;
using System.Collections.Concurrent;
using System.Security.Cryptography;
using System.Globalization;
using System.Drawing;
using System.Drawing.Imaging;
using System.Windows;
using System.Windows.Media.Imaging;
using System.Windows.Threading;

namespace RemoteDevTerminal;

public partial class MainWindow : Window
{
    private readonly Dictionary<string, SshTerminalSession> _sessions = new(StringComparer.Ordinal);
    private readonly Dictionary<string, JsonObject> _sessionHosts = new(StringComparer.Ordinal);
    private readonly ConcurrentDictionary<string, TaskCompletionSource<JsonElement>> _mcpCalls = new(StringComparer.Ordinal);
    private readonly ConcurrentDictionary<string, Lazy<(string Address, int Port, DateTime ExpiresAt)>> _sshEndpointCache = new(StringComparer.Ordinal);
    private readonly ConcurrentDictionary<string, string> _announcedSshEndpoints = new(StringComparer.Ordinal);
    private readonly ConcurrentDictionary<string, SemaphoreSlim> _remoteAutoConfirmSetupLocks = new(StringComparer.Ordinal);
    private readonly ConcurrentDictionary<string, byte> _installedRemoteAutoConfirmHosts = new(StringComparer.Ordinal);
    private readonly ConcurrentDictionary<string, byte> _uploadedRemoteSidecars = new(StringComparer.Ordinal);
    private readonly SemaphoreSlim _syncLock = new(1, 1);
    private McpServer? _mcpServer;
    private bool _ready;
    private volatile bool _disposed;
    private volatile bool _syncInFlight;
    private volatile bool _syncPending;
    private bool _metricsInFlight;
    private bool _quotaInFlight;
    private readonly DispatcherTimer _syncTimer = new();
    private readonly DispatcherTimer _metricsTimer = new();
    private readonly DispatcherTimer _quotaTimer = new();

    public MainWindow() => InitializeComponent();

    private async void Window_Loaded(object sender, RoutedEventArgs e)
    {
        try
        {
            await Browser.EnsureCoreWebView2Async();
            var core = Browser.CoreWebView2;
            core.Settings.AreDevToolsEnabled = false;
            core.Settings.AreDefaultContextMenusEnabled = false;
            core.Settings.IsStatusBarEnabled = false;
            core.Settings.IsZoomControlEnabled = false;
            core.SetVirtualHostNameToFolderMapping("rdt.local", Path.Combine(AppContext.BaseDirectory, "www"), CoreWebView2HostResourceAccessKind.DenyCors);
            core.NavigationStarting += (_, args) =>
            {
                if (!args.Uri.StartsWith("https://rdt.local/", StringComparison.OrdinalIgnoreCase)) args.Cancel = true;
            };
            core.WebMessageReceived += Core_WebMessageReceived;
            core.NavigationCompleted += (_, args) =>
            {
                if (!args.IsSuccess) return;
                _ready = true;
                SendConfig();
                ConfigureSyncTimer();
                ConfigureRefreshTimers();
                StartMcpServer();
                SystemEvents.PowerModeChanged += OnPowerModeChanged;
                NetworkChange.NetworkAddressChanged += OnNetworkAddressChanged;
            };
            Browser.Source = new Uri("https://rdt.local/index.html");
        }
        catch (Exception ex)
        {
            MessageBox.Show(this,
                "Remote Dev Terminal 无法启动 WebView2。请检查 Microsoft Edge WebView2 Runtime 是否可用。\n\n" + ex.Message,
                "Remote Dev Terminal", MessageBoxButton.OK, MessageBoxImage.Error);
            Close();
        }
    }

    private void Core_WebMessageReceived(object? sender, CoreWebView2WebMessageReceivedEventArgs e)
    {
        try
        {
            using var document = JsonDocument.Parse(e.WebMessageAsJson);
            var message = document.RootElement;
            var action = Text(message, "action");
            switch (action)
            {
                case "load-config": SendConfig(); break;
                case "save-config": SaveConfig(message); break;
                case "connect": Connect(message); break;
                case "input": Input(message); break;
                case "resize": Resize(message); break;
                case "close": CloseSession(Text(message, "id"), terminateRemote: !message.TryGetProperty("terminate_remote", out var terminateProp) || terminateProp.ValueKind != JsonValueKind.False); break;
                case "clear-host-password": ClearHostPassword(message); break;
                case "upload-image": _ = UploadImageAsync(message); break;
                case "upload-file": _ = UploadFileAsync(message); break;
                case "read-clipboard-image": ReadClipboardImage(message); break;
                case "write-clipboard-text": WriteClipboardText(message); break;
                case "remote-auto-confirm": _ = RemoteAutoConfirmAsync(e.WebMessageAsJson); break;
                case "upload-image-path": _ = UploadImagePathAsync(message); break;
                case "get-ssh-public-key": _ = GetSshPublicKeyAsync(message); break;
                case "sync-auth": _ = SyncAuthAsync(message); break;
                case "sync-now": _ = SyncNowAsync(manual: true); break;
                case "mcp-info": ShowMcpInfo(); break;
                case "delete-host-profile": _ = DeleteHostProfileAsync(Text(message, "host_id")); break;
                case "session-sync": HandleSessionSyncMessage(message); break;
                case "record-operation-log": _ = RecordOperationLogAsync(message); break;
                case "sync-operation-logs": _ = SyncOperationLogsActionAsync(); break;
                case "browse-directories": _ = BrowseDirectoriesAsync(message); break;
                case "browse-files": _ = BrowseRemoteFilesAsync(message, search: false); break;
                case "search-files": _ = BrowseRemoteFilesAsync(message, search: true); break;
                case "download-remote-file": _ = DownloadRemoteFileAsync(message); break;
                case "admin-users": _ = GetAdminUsersAsync(); break;
                case "admin-user-save": _ = SaveAdminUserAsync(message); break;
                case "admin-user-delete": _ = DeleteAdminUserAsync(Number(message, "user_id", 0)); break;
                case "mcp-result": ResolveMcpCall(message); break;
                case "jarvis-load-settings": HandleJarvisSettings(message, save: false); break;
                case "jarvis-save-settings": HandleJarvisSettings(message, save: true); break;
                case "jarvis-complete": _ = CompleteJarvisAsync(Text(message, "id"), message.GetProperty("messages").GetRawText()); break;
                case "jarvis-dispatch": DispatchJarvis(message); break;
            }
        }
        catch (Exception ex) { Send(new { type = "notice", message = ex.Message }); }
    }

    private void HandleJarvisSettings(JsonElement message, bool save)
    {
        var id = Text(message, "id");
        try
        {
            if (save) JarvisModel.Save(message.GetProperty("settings"));
            Send(new { type = "jarvis-result", id, result = JarvisModel.Load() });
        }
        catch (Exception error) { Send(new { type = "jarvis-result", id, error = error.Message }); }
    }

    private async Task CompleteJarvisAsync(string id, string messages)
    {
        try
        {
            var result = await Task.Run(() => JarvisModel.CompleteAsync(messages));
            Send(new { type = "jarvis-result", id, result });
        }
        catch (Exception error) { Send(new { type = "jarvis-result", id, error = error.Message }); }
    }

    private void DispatchJarvis(JsonElement message)
    {
        var id = Text(message, "id");
        try
        {
            if (!_sessions.TryGetValue(Text(message, "session_id"), out var session) || !session.TryWrite(Text(message, "data")))
                throw new InvalidOperationException("终端连接已断开。");
            Send(new { type = "jarvis-result", id, result = true });
        }
        catch (Exception error) { Send(new { type = "jarvis-result", id, error = error.Message }); }
    }

    private void SendConfig(JsonObject? remappedHostIds = null)
    {
        if (!_ready) return;
        try
        {
            var config = ConfigStore.Load();
            if (config["local_host"] is not JsonObject)
            {
                var home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
                config["local_host"] = new JsonObject
                {
                    ["id"] = "__local__",
                    ["name"] = "本机",
                    ["username"] = Environment.UserName,
                    ["is_local"] = true,
                    ["selected_agent"] = 0,
                    ["agents"] = config["agents"]?.DeepClone(),
                    ["directories"] = new JsonArray(new JsonObject { ["name"] = "用户目录", ["path"] = home }),
                    ["hidden"] = false
                };
            }
            if (config["hosts"] is JsonArray hosts)
            {
                foreach (var node in hosts.OfType<JsonObject>())
                {
                    var savedPassword = ReadHostPassword(Text(node, "credential_id"), Text(node, "username"));
                    node["credential_saved"] = savedPassword.Length > 0;
                    node["password"] = savedPassword;
                }
            }
            config["operation_logs"] = FilterOperationLogs(config["operation_logs"] as JsonArray, Text(config, "sync_username").Trim().ToLowerInvariant());
            Send(new { type = "config", config, remapped_hosts = remappedHostIds ?? new JsonObject() });
        }
        catch (Exception ex)
        {
            Send(new { type = "notice", message = ex.Message });
            Send(new { type = "config", config = new JsonObject { ["hosts"] = new JsonArray(), ["agents"] = new JsonArray() } });
        }
    }

    private void SaveConfig(JsonElement message)
    {
        var previousConfig = ConfigStore.Load();
        var node = JsonNode.Parse(message.GetProperty("config").GetRawText()) as JsonObject
            ?? throw new InvalidDataException("收到的配置格式无效。");
        if (Bool(node, "offline_mode") != Bool(previousConfig, "offline_mode"))
        {
            if (Bool(node, "offline_mode")) ConfigStore.ActivateOffline();
            else ConfigStore.ActivateLastAccount();
            var target = ConfigStore.Load();
            target["offline_mode"] = Bool(node, "offline_mode");
            if (Text(target, "sync_url").Length == 0) target["sync_url"] = Text(node, "sync_url");
            ConfigStore.Save(target);
            Send(new { type = "saved" });
            SendConfig();
            ConfigureSyncTimer();
            return;
        }
        var dirtyCredentialHosts = StringSet(previousConfig["dirty_host_credentials"]);
        if (node["hosts"] is JsonArray hosts)
        {
            var previousHosts = (previousConfig["hosts"] as JsonArray ?? new JsonArray()).OfType<JsonObject>().ToList();
            foreach (var host in hosts.OfType<JsonObject>())
            {
                var previous = previousHosts.FirstOrDefault(item => Text(item, "id") == Text(host, "id"));
                host.Remove("credential_saved");
                host.Remove("password");
                host.Remove("credential_id");
                if (previous?["credential_id"] is { } reference) host["credential_id"] = reference.DeepClone();
            }
            if (message.TryGetProperty("ssh_password_change", out var change))
            {
                var hostId = Text(change, "host_id");
                var host = hosts.OfType<JsonObject>().FirstOrDefault(item => Text(item, "id") == hostId)
                    ?? throw new InvalidDataException("找不到要保存 SSH 密码的主机。");
                var credentialId = Text(host, "credential_id");
                if (credentialId.Length == 0) credentialId = Text(host, "id");
                if (credentialId.Length == 0) throw new InvalidDataException("主机凭据 ID 为空。");
                var password = Text(change, "password");
                if (password.Length == 0)
                {
                    CredentialStore.Delete("RemoteDevTerminal:host:" + credentialId);
                    host.Remove("credential_id");
                }
                else
                {
                    CredentialStore.Write("RemoteDevTerminal:host:" + credentialId, Text(host, "username"), password);
                    host["credential_id"] = credentialId;
                }
                dirtyCredentialHosts.Add(hostId);
            }
        }
        node["dirty_host_credentials"] = JsonArrayFrom(dirtyCredentialHosts);
        if (previousConfig["pending_session_sync"] is JsonArray pendingSessions)
            node["pending_session_sync"] = pendingSessions.DeepClone();
        if (previousConfig["operation_logs"] is JsonArray operationLogs)
            node["operation_logs"] = operationLogs.DeepClone();
        if (node["shared_sessions"] is null && previousConfig["shared_sessions"] is JsonObject sharedSessions)
            node["shared_sessions"] = sharedSessions.DeepClone();
        var syncServiceChanged = SyncServiceUrl(node) != SyncServiceUrl(previousConfig);
        node["sync_token"] = syncServiceChanged ? "" : Text(previousConfig, "sync_token");
        node["sync_username"] = syncServiceChanged ? "" : Text(previousConfig, "sync_username");
        node["sync_is_admin"] = !syncServiceChanged && Bool(previousConfig, "sync_is_admin");
        ConfigStore.Save(node);
        var previousTheme = Text(previousConfig, "theme");
        var newTheme = Text(node, "theme");
        if (newTheme.Length > 0 && newTheme != previousTheme && !Bool(node, "offline_mode"))
        {
            var url = Text(node, "sync_url").TrimEnd('/');
            var token = Text(node, "sync_token");
            if (url.Length > 0 && token.Length > 0)
            {
                _ = Task.Run(async () =>
                {
                    try { await SyncRequestAsync(url + "/v1/preferences", "PUT", token, new { theme = newTheme }).ConfigureAwait(false); }
                    catch { }
                });
            }
        }
        Send(new { type = "saved" });
        if (syncServiceChanged || message.TryGetProperty("ssh_password_change", out _)) SendConfig();
        ConfigureSyncTimer();
        if ((StringSet(node["dirty_workspaces"]).Count > 0
                || StringSet(node["dirty_workspace_orders"]).Count > 0
                || StringSet(node["dirty_host_profiles"]).Count > 0
                || StringSet(node["dirty_host_credentials"]).Count > 0
                || StringSet(node["dirty_agent_hosts"]).Count > 0)
            && Bool(node, "auto_sync_enabled")
            && !Bool(node, "offline_mode")
            && Text(node, "sync_token").Length > 0)
        {
            _ = SyncNowAsync(manual: false);
        }
        ConfigureRefreshTimers();
    }

    private void Connect(JsonElement message)
    {
        var id = Text(message, "id");
        if (id.Length is < 8 or > 64 || id.Any(c => !Uri.IsHexDigit(c)))
            throw new ArgumentException("终端 ID 无效。");
        var attempt = Number(message, "attempt", 0);
        try { Connect(message, id, attempt); }
        catch (Exception ex) { Send(new { type = "error", id, attempt, message = ex.Message }); }
    }

    private void Connect(JsonElement message, string id, int attempt)
    {
        CloseSession(id, terminateRemote: false);

        var restoreOnly = message.TryGetProperty("restore_only", out var restoreProp) && restoreProp.ValueKind == JsonValueKind.True;
        var forceReprobe = message.TryGetProperty("force_reprobe", out var reprobeProp) && reprobeProp.ValueKind == JsonValueKind.True;

        var requestedHost = message.GetProperty("host");
        var currentHost = (ConfigStore.Load()["hosts"] as JsonArray)?.OfType<JsonObject>()
            .FirstOrDefault(item => Text(item, "id") == Text(requestedHost, "id"));
        using var currentHostDocument = currentHost is null ? null : JsonDocument.Parse(currentHost.ToJsonString());
        var host = currentHostDocument?.RootElement ?? requestedHost;
        var workspace = message.GetProperty("workspace");
        var agent = message.GetProperty("agent");
        var username = Text(host, "username");
        var isLocal = host.TryGetProperty("is_local", out var localValue) && localValue.ValueKind == JsonValueKind.True;
        var (address, port) = isLocal ? ("本机", 0) : ResolveSshEndpoint(host, forceReprobe);
        if (!isLocal) Send(new { type = "endpoint-selected", id, attempt, address, port });

        var session = new SshTerminalSession(id);
        var hostNode = JsonNode.Parse(host.GetRawText()) as JsonObject ?? new JsonObject();
        _sessionHosts[id] = hostNode;
        var savedPassword = !isLocal && currentHost is not null ? ReadHostPassword(Text(currentHost, "credential_id"), username) : "";
        session.DataReceived += bytes => Dispatcher.BeginInvoke(() =>
        {
            if (_sessions.TryGetValue(id, out var current) && ReferenceEquals(current, session))
                Send(new { type = "output", id, attempt, data = Convert.ToBase64String(bytes) });
        });
        session.Ready += canResume => Dispatcher.BeginInvoke(() =>
        {
            if (_sessions.TryGetValue(id, out var current) && ReferenceEquals(current, session))
                Send(new { type = "connected", id, attempt, can_resume = canResume });
        });
        session.Exited += code => Dispatcher.BeginInvoke(() =>
        {
            if (_sessions.TryGetValue(id, out var current) && ReferenceEquals(current, session))
            {
                _sessions.Remove(id);
                _sessionHosts.Remove(id);
                session.Dispose();
                Send(new { type = "closed", id, attempt, code, remote_session_missing = restoreOnly && code == SshTerminalSession.MissingSessionExitCode });
            }
        }, DispatcherPriority.ContextIdle);

        _sessions[id] = session;
        try
        {
            if (isLocal)
                session.StartLocal(Text(workspace, "path"), Text(agent, "command"), Number(message, "cols", 100), Number(message, "rows", 30));
            else
                session.Start(username, address, port, Text(workspace, "path"), Text(agent, "command"),
                    Number(message, "cols", 100), Number(message, "rows", 30), savedPassword, restoreOnly);
        }
        catch
        {
            _sessions.Remove(id);
            _sessionHosts.Remove(id);
            session.Dispose();
            throw;
        }
    }

    private void Input(JsonElement message)
    {
        var id = Text(message, "id");
        if (_sessions.TryGetValue(id, out var session)) session.Write(Text(message, "data"));
    }

    private async Task RemoteAutoConfirmAsync(string serializedMessage)
    {
        using var requestDocument = JsonDocument.Parse(serializedMessage);
        var message = requestDocument.RootElement;
        var requestId = Text(message, "request_id");
        var id = Text(message, "id");
        var attempt = Number(message, "attempt", 0);
        var operation = Text(message, "operation");
        var enabled = message.TryGetProperty("enabled", out var enabledValue) && enabledValue.ValueKind == JsonValueKind.True;
        var delaySeconds = Math.Min(30, Math.Max(1, Number(message, "delay_seconds", 3)));
        var leaseAction = Text(message, "lease_action");
        var owner = Text(message, "owner");
        var ttlSeconds = Math.Min(30, Math.Max(2, Number(message, "ttl_seconds", 8)));
        var eventId = Text(message, "event_id");
        var remoteSessionId = Text(message, "remote_session_id");
        if (!_sessions.ContainsKey(id) || !_sessionHosts.TryGetValue(id, out var host) || Bool(host, "is_local"))
        {
            Send(new { type = "remote-auto-confirm-result", request_id = requestId, id, attempt, error = "远程终端会话已关闭。" });
            return;
        }

        JsonObject? result = null;
        string? errorMessage = null;
        var hostClone = Clone(host);
        var hostKey = Text(host, "id") + "|" + Text(host, "username");
        try
        {
            var pane = RemotePaneName(remoteSessionId);
            switch (operation)
            {
                case "sync":
                    var setupLock = _remoteAutoConfirmSetupLocks.GetOrAdd(hostKey, _ => new SemaphoreSlim(1, 1));
                    await setupLock.WaitAsync().ConfigureAwait(false);
                    try
                    {
                        if (!_installedRemoteAutoConfirmHosts.ContainsKey(hostKey))
                        {
                            await EnsureRemoteAutoConfirmSidecarAsync(hostClone, hostKey).ConfigureAwait(false);
                            await RunRemoteAutoConfirmRequestAsync(hostClone, "install", null).ConfigureAwait(false);
                            _installedRemoteAutoConfirmHosts.TryAdd(hostKey, 0);
                        }
                    }
                    finally { setupLock.Release(); }

                    var configuration = await RunRemoteAutoConfirmRequestAsync(hostClone, "configure", new Dictionary<string, object?>
                    {
                        ["enabled"] = enabled,
                        ["monitoring_enabled"] = true,
                        ["delay_seconds"] = delaySeconds,
                    }).ConfigureAwait(false);
                    JsonElement? started = await RunRemoteAutoConfirmRequestAsync(hostClone, "start", new Dictionary<string, object?>
                    {
                        ["session_id"] = pane,
                    }).ConfigureAwait(false);
                    if (started is not JsonElement startedReply || startedReply.GetProperty("status").GetString() != "running")
                        throw new InvalidOperationException("远端任务监视器未进入运行状态。");
                    result = new JsonObject
                    {
                        ["configure_reply"] = JsonNode.Parse(configuration.GetRawText()),
                        ["start_reply"] = started is { } startedValue ? JsonNode.Parse(startedValue.GetRawText()) : null,
                    };
                    break;
                case "input-lease":
                    result = JsonNode.Parse((await RunRemoteAutoConfirmRequestAsync(hostClone, "input-lease", new Dictionary<string, object?>
                    {
                        ["session_id"] = pane,
                        ["owner"] = owner,
                        ["action"] = leaseAction,
                        ["ttl_seconds"] = ttlSeconds,
                    }).ConfigureAwait(false)).GetRawText()) as JsonObject;
                    break;
                case "events":
                    result = JsonNode.Parse((await RunRemoteAutoConfirmRequestAsync(hostClone, "events", null).ConfigureAwait(false)).GetRawText()) as JsonObject;
                    break;
                case "ack":
                    result = JsonNode.Parse((await RunRemoteAutoConfirmRequestAsync(hostClone, "ack", new Dictionary<string, object?>
                    {
                        ["event_id"] = eventId,
                    }).ConfigureAwait(false)).GetRawText()) as JsonObject;
                    break;
                default:
                    throw new ArgumentException("不支持的远端自动确认操作。");
            }
        }
        catch (Exception ex) { errorMessage = ex.Message; }
        await Dispatcher.InvokeAsync(() => Send(new
        {
            type = "remote-auto-confirm-result",
            request_id = requestId,
            id,
            attempt,
            result,
            error = errorMessage,
        })).Task.ConfigureAwait(false);
    }

    private async Task EnsureRemoteAutoConfirmSidecarAsync(JsonObject host, string hostKey)
    {
        if (_uploadedRemoteSidecars.ContainsKey(hostKey)) return;
        using var stream = typeof(MainWindow).Assembly.GetManifestResourceStream("RemoteDevTerminal.rdt_auto_confirm.py")
            ?? throw new InvalidOperationException("Windows 程序中没有打包远端自动确认组件。");
        using var buffer = new MemoryStream();
        await stream.CopyToAsync(buffer).ConfigureAwait(false);
        var bytes = buffer.ToArray();
        const string upload = "umask 077; d=\"$HOME/.cache/remote-dev-terminal/auto-confirm\"; mkdir -p \"$d\" && tmp=\"$d/.rdt_auto_confirm.py.tmp.$$\" && cat > \"$tmp\" && chmod 700 \"$tmp\" && mv -f \"$tmp\" \"$d/rdt_auto_confirm.py\"";
        var (exitCode, _, stderr) = await RunSshCommandAsync(host, upload, bytes, 30_000).ConfigureAwait(false);
        if (exitCode != 0) throw new InvalidOperationException(stderr.Trim().Length > 0 ? stderr.Trim() : "上传远端自动确认组件失败。");
        _uploadedRemoteSidecars.TryAdd(hostKey, 0);
    }

    private async Task<JsonElement> RunRemoteAutoConfirmRequestAsync(JsonObject host, string operation, IDictionary<string, object?>? fields)
    {
        var request = new Dictionary<string, object?>
        {
            ["protocol_version"] = 1,
            ["operation"] = operation,
        };
        if (fields is not null)
            foreach (var field in fields) request[field.Key] = field.Value;
        var bytes = JsonSerializer.SerializeToUtf8Bytes(request);
        const string command = "python3 \"$HOME/.cache/remote-dev-terminal/auto-confirm/rdt_auto_confirm.py\"";
        var (exitCode, output, error) = await RunSshCommandAsync(host, command, bytes, 20_000).ConfigureAwait(false);
        var line = output.Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries)
            .LastOrDefault(value => value.TrimStart().StartsWith("{", StringComparison.Ordinal));
        if (line is null)
            throw new InvalidOperationException(error.Trim().Length > 0 ? error.Trim() : $"远端自动确认操作失败，退出码 {exitCode}。");
        using var document = JsonDocument.Parse(line);
        var root = document.RootElement;
        if (root.TryGetProperty("protocol_version", out var version) && version.GetInt32() != 1)
            throw new InvalidOperationException("远端自动确认协议版本不兼容，请更新 Windows 客户端。");
        if (!root.TryGetProperty("ok", out var ok) || ok.ValueKind != JsonValueKind.True)
            throw new InvalidOperationException(root.TryGetProperty("error", out var remoteError)
                ? remoteError.GetString() ?? "远端自动确认操作失败。"
                : error.Trim().Length > 0 ? error.Trim() : "远端自动确认操作失败。");
        return root.Clone();
    }

    private static string RemotePaneName(string sessionId)
    {
        var safe = new string(sessionId.Where(Uri.IsHexDigit).Take(18).ToArray()).ToLowerInvariant();
        if (safe.Length < 8) throw new ArgumentException("终端会话 ID 无效，无法协调远端自动确认。");
        return "rdt_" + safe;
    }

    private void Resize(JsonElement message)
    {
        var id = Text(message, "id");
        if (_sessions.TryGetValue(id, out var session))
            session.Resize(Number(message, "cols", 100), Number(message, "rows", 30));
    }

    private void CloseSession(string id, bool terminateRemote = false)
    {
        if (!_sessions.TryGetValue(id, out var session)) return;
        _sessions.Remove(id);
        _sessionHosts.TryGetValue(id, out var host);
        _sessionHosts.Remove(id);
        session.Dispose();
        if (terminateRemote && host is not null && !Bool(host, "is_local"))
        {
            var hostClone = Clone(host);
            var remoteCommand = SshTerminalSession.BuildCloseRemoteSessionCommand(id);
            if (remoteCommand.Length > 0)
            {
                _ = Task.Run(async () =>
                {
                    try { await RunSshCommandAsync(hostClone, remoteCommand, null, 10_000).ConfigureAwait(false); }
                    catch { }
                });
            }
        }
    }

    private static string ReadHostPassword(string credentialId, string username)
    {
        if (credentialId.Length == 0) return "";
        var credential = CredentialStore.Read("RemoteDevTerminal:host:" + credentialId);
        return credential is { } saved && saved.UserName == username ? saved.Secret : "";
    }

    private void ClearHostPassword(JsonElement message)
    {
        var id = Text(message, "credential_id");
        if (id.Length > 0) CredentialStore.Delete("RemoteDevTerminal:host:" + id);
    }

    private async Task SyncAuthAsync(JsonElement message)
    {
        var mode = Text(message, "mode");
        try
        {
            var config = ConfigStore.Load();
            var url = SyncServiceUrl(config);
            if (url.Length == 0) throw new InvalidOperationException("请先填写同步服务地址并保存设置。");
            string resultMessage;
            if (mode == "login")
            {
                var username = Text(message, "username").Trim();
                var password = Text(message, "password");
                var response = await SyncRequestAsync(url + "/v1/auth/login", "POST", null,
                    new { username, password });
                using var document = JsonDocument.Parse(response);
                var root = document.RootElement;
                var token = Text(root, "access_token");
                if (token.Length == 0) throw new InvalidDataException("同步服务没有返回登录令牌。");
                var account = Text(root, "username");
                ConfigStore.ActivateAccount(account);
                config = ConfigStore.Load();
                config["sync_url"] = url;
                CredentialStore.Write("RemoteDevTerminal:sync:" + account.ToLowerInvariant(), account, password);
                config["sync_token"] = token;
                config["sync_username"] = account;
                config["sync_is_admin"] = root.TryGetProperty("is_admin", out var admin) && admin.ValueKind == JsonValueKind.True;
                var serverTheme = Text(root, "theme");
                if (serverTheme.Length > 0) config["theme"] = serverTheme;
                resultMessage = "同步账号登录成功。";
            }
            else
            {
                var token = Text(config, "sync_token");
                if (token.Length > 0)
                {
                    try { await SyncRequestAsync(url + "/v1/auth/logout", "POST", token, new { }); }
                    catch (SyncHttpException ex) when (ex.StatusCode == 401) { }
                }
                config = ReloadSyncConfig(url);
                var username = Text(config, "sync_username");
                if (username.Length > 0) CredentialStore.Delete("RemoteDevTerminal:sync:" + username.ToLowerInvariant());
                config["sync_token"] = ""; config["sync_username"] = ""; config["sync_is_admin"] = false;
                config["shared_sessions"] = new JsonObject();
                resultMessage = "已退出同步账号。";
            }
            ConfigStore.Save(config);
            ConfigureSyncTimer();
            SendConfig();
            Send(new { type = "sync-auth-result", success = true, auth = true, message = resultMessage });
        }
        catch (Exception ex)
        {
            Send(new { type = "sync-auth-result", success = false, auth = true, message = ex.Message });
        }
    }

    private static string SyncServiceUrl(JsonObject config) => Text(config, "sync_url").Trim().TrimEnd('/');

    private static JsonObject ReloadSyncConfig(string url)
    {
        var config = ConfigStore.Load();
        if (SyncServiceUrl(config) != url) throw new InvalidOperationException("同步服务地址已更改，请重试。");
        return config;
    }

    private async Task SyncNowAsync(bool manual)
    {
        if (_disposed) return;
        if (!manual && _syncInFlight)
        {
            _syncPending = true;
            return;
        }
        await _syncLock.WaitAsync().ConfigureAwait(false);
        _syncPending = false;
        _syncInFlight = true;
        var syncUrl = "";
        var syncToken = "";
        try
        {
            if (_disposed) return;
            var config = ConfigStore.Load();
            if (Bool(config, "offline_mode")) throw new InvalidOperationException("当前处于离线模式，已跳过跨设备同步。");
            var url = syncUrl = SyncServiceUrl(config);
            var token = syncToken = Text(config, "sync_token");
            if (url.Length == 0 || token.Length == 0) throw new InvalidOperationException("请先填写同步服务地址并登录账号。");
            var syncResult = await SynchronizeAccountAsync(config, url, token).ConfigureAwait(false);
            var remoteTheme = "";
            try
            {
                var pref = ParseObject(await SyncRequestAsync(url + "/v1/preferences", "GET", token, null).ConfigureAwait(false));
                remoteTheme = Text(pref, "theme");
            }
            catch { }
            if (_disposed || Dispatcher.HasShutdownStarted) return;
            await Dispatcher.InvokeAsync(() =>
            {
                if (_disposed) return;
                var latest = ConfigStore.Load();
                if (Bool(latest, "offline_mode") || SyncServiceUrl(latest) != url || Text(latest, "sync_token") != token) return;
                if (remoteTheme.Length > 0 && Text(latest, "theme") != remoteTheme)
                {
                    latest["theme"] = remoteTheme;
                    ConfigStore.Save(latest);
                }
                if (manual) Send(new { type = "sync-auth-result", success = true, manual = true, message = "主机、Agent、工作区和共享会话已同步。" });
                SendConfig(syncResult.RemappedHostIds);
                Send(new { type = "sync-sessions", hosts = syncResult.SyncedSessions, remapped_hosts = syncResult.RemappedHostIds });
            }).Task.ConfigureAwait(false);
        }
        catch (OperationCanceledException) when (_disposed || Dispatcher.HasShutdownStarted) { }
        catch (Exception ex)
        {
            if (!_disposed && !Dispatcher.HasShutdownStarted)
            {
                Dispatcher.BeginInvoke(() =>
                {
                    if (_disposed) return;
                    if (ex is SyncHttpException http && http.StatusCode == 401)
                    {
                        var expired = ConfigStore.Load();
                        if (SyncServiceUrl(expired) == syncUrl && Text(expired, "sync_token") == syncToken)
                        {
                            expired["sync_token"] = "";
                            expired["sync_is_admin"] = false;
                            ConfigStore.Save(expired);
                            ConfigureSyncTimer();
                            SendConfig();
                        }
                    }
                    Send(new { type = "sync-auth-result", success = false, manual, message = ex.Message });
                });
            }
        }
        finally
        {
            var rerun = _syncPending && !_disposed;
            _syncPending = false;
            _syncInFlight = false;
            _syncLock.Release();
            if (rerun) _ = SyncNowAsync(manual: false);
        }
    }

    private static async Task<string> SyncRequestAsync(string url, string method, string? token, object? payload)
    {
        var request = (HttpWebRequest)WebRequest.Create(url);
        request.Method = method; request.Timeout = 10000; request.ReadWriteTimeout = 10000;
        request.ContentType = "application/json";
        if (!string.IsNullOrEmpty(token)) request.Headers[HttpRequestHeader.Authorization] = "Bearer " + token;
        if (payload is not null)
        {
            var bytes = Encoding.UTF8.GetBytes(JsonSerializer.Serialize(payload));
            request.ContentLength = bytes.Length;
            using var stream = await request.GetRequestStreamAsync().ConfigureAwait(false);
            await stream.WriteAsync(bytes, 0, bytes.Length).ConfigureAwait(false);
        }
        try
        {
            using var response = (HttpWebResponse)await request.GetResponseAsync().ConfigureAwait(false);
            using var reader = new StreamReader(response.GetResponseStream(), Encoding.UTF8);
            return await reader.ReadToEndAsync().ConfigureAwait(false);
        }
        catch (WebException ex) when (ex.Response is HttpWebResponse response)
        {
            using (response)
            using (var reader = new StreamReader(response.GetResponseStream(), Encoding.UTF8))
            {
                var body = await reader.ReadToEndAsync().ConfigureAwait(false);
                var errorMessage = body.Length == 0 ? ex.Message : body;
                try { using var document = JsonDocument.Parse(body); if (document.RootElement.TryGetProperty("error", out var error)) errorMessage = error.GetString() ?? errorMessage; }
                catch (JsonException) { }
                int? revision = null;
                try
                {
                    using var document = JsonDocument.Parse(body);
                    if (document.RootElement.TryGetProperty("revision", out var revisionValue) && revisionValue.TryGetInt32(out var parsedRevision)) revision = parsedRevision;
                }
                catch (JsonException) { }
                throw new SyncHttpException((int)response.StatusCode, errorMessage, ex, revision);
            }
        }
    }

    private void ConfigureSyncTimer()
    {
        try
        {
            var config = ConfigStore.Load();
            if (!Bool(config, "auto_sync_enabled") || Bool(config, "offline_mode") || Text(config, "sync_token").Length == 0)
            {
                _syncTimer.Stop();
                return;
            }
            var wasEnabled = _syncTimer.IsEnabled;
            var seconds = Math.Max(5, Math.Min(300, Int(config["sync_interval_seconds"], 5)));
            _syncTimer.Interval = TimeSpan.FromSeconds(seconds);
            if (!wasEnabled)
            {
                _syncTimer.Tick -= SyncTimer_Tick;
                _syncTimer.Tick += SyncTimer_Tick;
                _syncTimer.Start();
                _ = SyncNowAsync(manual: false);
            }
        }
        catch { _syncTimer.Stop(); }
    }

    private async void SyncTimer_Tick(object? sender, EventArgs e) => await SyncNowAsync(manual: false);

    private void ConfigureRefreshTimers()
    {
        var config = ConfigStore.Load();
        var endpointProbes = ProbeConfiguredSshEndpointsAsync(config["hosts"] as JsonArray);
        _metricsTimer.Interval = TimeSpan.FromSeconds(Math.Max(5, Math.Min(300, Int(config["host_metrics_interval_seconds"], 5))));
        _quotaTimer.Interval = TimeSpan.FromSeconds(Math.Max(15, Math.Min(300, Int(config["agent_quota_interval_seconds"], 60))));
        if (!_metricsTimer.IsEnabled) { _metricsTimer.Tick += MetricsTimer_Tick; _metricsTimer.Start(); }
        if (!_quotaTimer.IsEnabled) { _quotaTimer.Tick += QuotaTimer_Tick; _quotaTimer.Start(); }
        _ = RefreshInitialDataAsync(endpointProbes);
    }

    private Task ProbeConfiguredSshEndpointsAsync(JsonArray? hosts)
    {
        var jobs = (hosts?.OfType<JsonObject>() ?? Enumerable.Empty<JsonObject>()).Select(host =>
        {
            var serializedHost = host.ToJsonString();
            return Task.Run(() =>
            {
                try
                {
                    using var document = JsonDocument.Parse(serializedHost);
                    ResolveSshEndpoint(document.RootElement);
                }
                catch { }
            });
        }).ToArray();
        return Task.WhenAll(jobs);
    }

    private async Task RefreshInitialDataAsync(Task endpointProbes)
    {
        await endpointProbes.ConfigureAwait(false);
        await Task.WhenAll(RefreshHostMetricsAsync(), RefreshAgentQuotasAsync()).ConfigureAwait(false);
    }

    private async void MetricsTimer_Tick(object? sender, EventArgs e) => await RefreshHostMetricsAsync();
    private async void QuotaTimer_Tick(object? sender, EventArgs e) => await RefreshAgentQuotasAsync();

    private async Task RefreshHostMetricsAsync()
    {
        if (_metricsInFlight || !_ready) return;
        _metricsInFlight = true;
        try
        {
            var config = ConfigStore.Load();
            var hosts = config["hosts"] as JsonArray ?? new JsonArray();
            var jobs = hosts.OfType<JsonObject>().Select(async host =>
            {
                try
                {
                    var remote = "LC_ALL=C; export LC_ALL; if [ -r /proc/meminfo ] && [ -r /proc/stat ]; then mem=$(awk '/^MemTotal:/ {t=$2} /^MemAvailable:/ {a=$2} END {if(t>0 && a!=\"\") printf \"%.2f\",100*a/t}' /proc/meminfo); first=$(awk '/^cpu / {print $2,$3,$4,$5,$6,$7,$8,$9; exit}' /proc/stat); sleep 1; second=$(awk '/^cpu / {print $2,$3,$4,$5,$6,$7,$8,$9; exit}' /proc/stat); cpu=$(printf '%s\\n%s\\n' \"$first\" \"$second\" | awk 'NR==1 {for(i=1;i<=NF;i++) a[i]=$i; next} {for(i=1;i<=NF;i++) d[i]=$i-a[i]; total=0; for(i=1;i<=NF;i++) total+=d[i]; if(total>0) printf \"%.2f\",100*(total-d[4]-d[5])/total}'); fi; printf '\\nRDT_METRICS %s %s\\n' \"$mem\" \"$cpu\"";
                    var result = await RunSshCommandAsync(host, remote, null, 15_000).ConfigureAwait(false);
                    if (result.ExitCode != 0) return;
                    var line = result.Output.Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries).LastOrDefault(x => x.StartsWith("RDT_METRICS ", StringComparison.Ordinal));
                    if (line is null) return;
                    var values = line.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries);
                    if (values.Length != 3 || !double.TryParse(values[1], NumberStyles.Float, CultureInfo.InvariantCulture, out var memory) || !double.TryParse(values[2], NumberStyles.Float, CultureInfo.InvariantCulture, out var cpu) || memory is < 0 or > 100 || cpu is < 0 or > 100) return;
                    var hostId = Text(host, "id");
                    Dispatcher.BeginInvoke(() => Send(new { type = "host-metrics", host_id = hostId, memory, cpu }));
                }
                catch { }
            }).ToArray();
            await Task.WhenAll(jobs).ConfigureAwait(false);
        }
        finally { _metricsInFlight = false; }
    }

    private async Task RefreshAgentQuotasAsync()
    {
        if (_quotaInFlight || !_ready) return;
        _quotaInFlight = true;
        try
        {
            var config = ConfigStore.Load();
            var hostList = config["hosts"] as JsonArray;
            var localHost = config["local_host"] as JsonObject;
            var host = Text(config, "current_host_id") == Text(localHost ?? new JsonObject(), "id") && localHost is not null
                ? localHost
                : hostList?.OfType<JsonObject>().FirstOrDefault(item => Text(item, "id") == Text(config, "current_host_id"))
                    ?? localHost
                    ?? hostList?.OfType<JsonObject>().FirstOrDefault();
            if (host is null) return;
            var hostId = Text(host, "id");
            var hostAgents = host["agents"] as JsonArray;
            var agents = hostAgents ?? config["agents"] as JsonArray ?? new JsonArray();
            using var throttle = new SemaphoreSlim(4);
            var jobs = agents.OfType<JsonObject>().Select(async agent =>
            {
                var command = Text(agent, "command");
                var firstWord = Regex.Match(command.TrimStart(), "^\"([^\"]+)\"|^'([^']+)'|^([^\\s\"']+)");
                if (!firstWord.Success) return;
                var executable = firstWord.Value.Trim('"', '\'');
                var name = executable.Replace('\\', '/').Split('/').Last().ToLowerInvariant();
                if (name is not ("codex" or "codex2" or "codx" or "agy" or "agy2" or "opencode")) return;
                string? error = null;
                JsonArray? quota = null;
                JsonObject? modelUsage = null;
                await throttle.WaitAsync().ConfigureAwait(false);
                try
                {
                    if (name == "opencode")
                    {
                        modelUsage = await ReadOpenCodeUsageAsync(host, executable).ConfigureAwait(false);
                        if (modelUsage is null) error = "未获取到 OpenCode 用量。请检查 SSH 连接，并确认远端 OpenCode 支持 stats --json。";
                    }
                    else
                    {
                        quota = name is "codex" or "codex2" or "codx"
                            ? await ReadCodexQuotaAsync(host, executable).ConfigureAwait(false)
                            : await ReadAgyQuotaAsync(host, executable).ConfigureAwait(false);
                        if (quota is null) error = "未获取到额度，请检查 SSH 连接和远端 Agent 登录状态。";
                    }
                }
                catch (Exception ex) { error = ex.Message; }
                finally { throttle.Release(); }
                Dispatcher.BeginInvoke(() => Send(new { type = "agent-quota", host_id = hostId, command, windows = quota ?? new JsonArray(), model_usage = modelUsage, error }));
            }).ToArray();
            await Task.WhenAll(jobs).ConfigureAwait(false);
        }
        finally { _quotaInFlight = false; }
    }

    private async Task<JsonObject?> ReadOpenCodeUsageAsync(JsonObject host, string executable)
    {
        const int days = 7;
        var remote = BuildQuotaCommand(executable, $"stats --days {days} --models --json");
        var result = await RunSshCommandAsync(host, remote, null, 25_000).ConfigureAwait(false);
        if (result.ExitCode != 0) return null;
        using var document = ParseFirstJsonObject(result.Output);
        if (document is null) return null;
        var root = document.RootElement;
        var usage = ReadOpenCodeTokens(root);
        if (usage is null) return null;
        var models = new JsonArray();
        if (root.TryGetProperty("models", out var entries) && entries.ValueKind == JsonValueKind.Array)
        {
            foreach (var entry in entries.EnumerateArray())
            {
                var tokens = ReadOpenCodeTokens(entry);
                if (tokens is null || !entry.TryGetProperty("model", out var model) || model.ValueKind != JsonValueKind.Object) continue;
                var id = Text(model, "id");
                if (id.Length == 0) continue;
                tokens["id"] = id;
                tokens["provider"] = Text(model, "providerID");
                tokens["variant"] = Text(model, "variant");
                models.Add(tokens);
            }
        }
        usage["days"] = days;
        usage["models"] = models;
        return usage;
    }

    private static JsonObject? ReadOpenCodeTokens(JsonElement entry)
    {
        if (entry.ValueKind != JsonValueKind.Object ||
            !entry.TryGetProperty("tokens", out var tokens) || tokens.ValueKind != JsonValueKind.Object ||
            !tokens.TryGetProperty("input", out var input) || input.ValueKind != JsonValueKind.Number || !input.TryGetInt64(out var inputCount) || inputCount < 0 ||
            !tokens.TryGetProperty("output", out var output) || output.ValueKind != JsonValueKind.Number || !output.TryGetInt64(out var outputCount) || outputCount < 0)
            return null;
        return new JsonObject { ["input"] = inputCount, ["output"] = outputCount };
    }

    private async Task<JsonArray?> ReadAgyQuotaAsync(JsonObject host, string executable)
    {
        var remote = BuildQuotaCommand(executable, "-p \"/usage\" --output-format json");
        var result = await RunSshCommandAsync(host, remote, null, 30_000).ConfigureAwait(false);
        if (result.ExitCode != 0) return null;
        using var doc = ParseFirstJsonObject(result.Output);
        if (doc is null) return null;
        if (!doc.RootElement.TryGetProperty("command", out var commandResult) || !commandResult.TryGetProperty("data", out var data) || !data.TryGetProperty("groups", out var groups)) return null;
        var windows = new Dictionary<int, JsonObject>();
        foreach (var group in groups.EnumerateArray())
        {
            var geminiGroup = Text(group, "name").Trim().Equals("Gemini Models", StringComparison.OrdinalIgnoreCase);
            if (!group.TryGetProperty("buckets", out var buckets)) continue;
            foreach (var bucket in buckets.EnumerateArray())
            {
                var id = Text(bucket, "id").ToLowerInvariant(); if (!id.Contains("gemini")) continue;
                var minutes = id.Contains("weekly") || id.Contains("7d") ? 10080 : id.Contains("5h") || id.Contains("session") ? 300 : 0;
                if (minutes == 0 || minutes == 10080 && !geminiGroup || !bucket.TryGetProperty("remaining_fraction", out var value) || !value.TryGetDouble(out var fraction)) continue;
                var remaining = Math.Max(0, Math.Min(100, (int)(fraction * 100)));
                var reset = bucket.TryGetProperty("reset_time", out var resetTime) ? FormatReset(resetTime.GetString()) : "";
                windows[minutes] = new JsonObject { ["label"] = minutes == 10080 ? "7d" : "5h", ["remaining"] = remaining, ["reset"] = reset };
            }
        }
        var resultArray = new JsonArray(); foreach (var pair in windows.OrderBy(pair => pair.Key)) resultArray.Add(pair.Value);
        return resultArray.Count > 0 ? resultArray : null;
    }

    private async Task<JsonArray?> ReadCodexQuotaAsync(JsonObject host, string executable)
    {
        var start = Bool(host, "is_local")
            ? CreateLocalAgentCommandStartInfo(executable, "app-server --listen stdio://")
            : CreateSshStartInfo(host, BuildQuotaCommand(executable, "app-server --listen stdio://"));
        using var process = new Process { StartInfo = start };
        if (!process.Start()) return null;
        _ = process.StandardError.ReadToEndAsync();
        try
        {
            process.StandardInput.WriteLine("{\"id\":1,\"method\":\"initialize\",\"params\":{\"clientInfo\":{\"name\":\"remote_dev_terminal\",\"version\":\"1.0\"}}}");
            process.StandardInput.Flush();
            using var initialized = await ReadJsonLineAsync(process, 1, 15_000).ConfigureAwait(false);
            if (initialized is null || initialized.RootElement.TryGetProperty("error", out _)) return null;
            process.StandardInput.WriteLine("{\"method\":\"initialized\",\"params\":{}}");
            process.StandardInput.WriteLine("{\"id\":2,\"method\":\"account/rateLimits/read\",\"params\":{}}");
            process.StandardInput.Flush();
            using var response = await ReadJsonLineAsync(process, 2, 15_000).ConfigureAwait(false);
            if (response is null || !response.RootElement.TryGetProperty("result", out var result) || !result.TryGetProperty("rateLimits", out var limits)) return null;
            var windows = new List<(int Minutes, int Remaining, string Reset)>();
            foreach (var name in new[] { "primary", "secondary" })
            {
                if (limits.ValueKind != JsonValueKind.Object || !limits.TryGetProperty(name, out var window) ||
                    window.ValueKind != JsonValueKind.Object ||
                    !window.TryGetProperty("windowDurationMins", out var mins) || mins.ValueKind != JsonValueKind.Number || !mins.TryGetInt32(out var minutes) ||
                    !window.TryGetProperty("usedPercent", out var used) || used.ValueKind != JsonValueKind.Number || !used.TryGetDouble(out var percent)) continue;
                var remaining = Math.Max(0, Math.Min(100, 100 - (int)percent));
                var reset = window.TryGetProperty("resetsAt", out var resets) && resets.ValueKind == JsonValueKind.Number &&
                    resets.TryGetInt64(out var timestamp) && timestamp is > 0 and <= 253402300799L
                    ? FormatReset(DateTimeOffset.FromUnixTimeSeconds(timestamp).ToString("O", CultureInfo.InvariantCulture)) : "";
                windows.Add((minutes, remaining, reset));
            }
            var chosen = new List<JsonObject>();
            var hourly = windows.Where(window => window.Minutes > 0 && window.Minutes < 1440).OrderBy(window => window.Minutes).FirstOrDefault();
            if (hourly.Minutes > 0) chosen.Add(new JsonObject { ["label"] = hourly.Minutes % 60 == 0 ? $"{hourly.Minutes / 60}h" : $"{hourly.Minutes}min", ["remaining"] = hourly.Remaining, ["reset"] = hourly.Reset });
            var weekly = windows.FirstOrDefault(window => window.Minutes == 10080);
            if (weekly.Minutes > 0) chosen.Add(new JsonObject { ["label"] = "7d", ["remaining"] = weekly.Remaining, ["reset"] = weekly.Reset });
            var array = new JsonArray(); foreach (var item in chosen) array.Add(item); return array.Count > 0 ? array : null;
        }
        finally { try { process.Kill(); } catch { } }
    }

    private static string BuildQuotaCommand(string executable, string arguments)
    {
        // Keep simple command names unquoted so the interactive login shell can expand aliases.
        var invocation = Regex.IsMatch(executable, "^[a-zA-Z0-9_]+$") ? executable : QuoteShell(executable);
        return "\"${SHELL:-/bin/bash}\" -l -i -c " + QuoteShell($"{invocation} {arguments}");
    }

    private static async Task<JsonDocument?> ReadJsonLineAsync(Process process, int expectedId, int timeoutMs)
    {
        var deadline = DateTime.UtcNow.AddMilliseconds(timeoutMs);
        while (DateTime.UtcNow < deadline)
        {
            var read = process.StandardOutput.ReadLineAsync();
            var wait = Task.Delay(Math.Max(1, (int)(deadline - DateTime.UtcNow).TotalMilliseconds));
            if (await Task.WhenAny(read, wait).ConfigureAwait(false) != read) return null;
            var line = await read.ConfigureAwait(false); if (line is null) return null;
            try
            {
                var document = JsonDocument.Parse(line);
                if (document.RootElement.ValueKind == JsonValueKind.Object &&
                    document.RootElement.TryGetProperty("id", out var id) && id.ValueKind == JsonValueKind.Number &&
                    id.TryGetInt32(out var value) && value == expectedId) return document;
                document.Dispose();
            }
            catch (JsonException) { }
        }
        return null;
    }

    private static JsonDocument? ParseFirstJsonObject(string text)
    {
        for (var start = 0; start < text.Length; start++)
        {
            if (text[start] != '{') continue;
            var depth = 0;
            var inString = false;
            var escaped = false;
            for (var index = start; index < text.Length; index++)
            {
                var character = text[index];
                if (inString)
                {
                    if (escaped) escaped = false;
                    else if (character == '\\') escaped = true;
                    else if (character == '"') inString = false;
                    continue;
                }
                if (character == '"') inString = true;
                else if (character == '{') depth++;
                else if (character == '}' && --depth == 0)
                {
                    try { return JsonDocument.Parse(text.Substring(start, index - start + 1)); }
                    catch (JsonException) { break; }
                }
            }
        }
        return null;
    }

    private static string FormatReset(string? timestamp)
    {
        if (string.IsNullOrWhiteSpace(timestamp)) return "";
        if (!DateTimeOffset.TryParse(timestamp, CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out var reset)) return "";
        var delta = reset - DateTimeOffset.UtcNow;
        return delta.TotalDays >= 1 ? Math.Floor(delta.TotalDays).ToString(CultureInfo.InvariantCulture) + "d" : delta.TotalSeconds > 0 ? "<1d" : "";
    }

    private async Task<(JsonObject SyncedSessions, JsonObject RemappedHostIds)> SynchronizeAccountAsync(JsonObject config, string url, string token)
    {
        var initialHostSettings = HostSettingsSnapshot(config);
        using var me = JsonDocument.Parse(await SyncRequestAsync(url + "/v1/auth/me", "GET", token, null).ConfigureAwait(false));
        var username = Text(me.RootElement, "username");
        var account = username.Trim().ToLowerInvariant();
        config["sync_username"] = username;
        config["sync_is_admin"] = me.RootElement.TryGetProperty("is_admin", out var isAdmin) && isAdmin.ValueKind == JsonValueKind.True;
        var dirtyHosts = StringSet(config["dirty_host_profiles"]);
        var dirtyCredentials = StringSet(config["dirty_host_credentials"]);
        var dirtyAgents = StringSet(config["dirty_agent_hosts"]);
        var deletedHosts = StringSet(config["deleted_host_profiles"]);
        foreach (var hostId in deletedHosts)
            await SyncRequestAsync(url + "/v1/hosts/" + Uri.EscapeDataString(hostId), "DELETE", token, null).ConfigureAwait(false);

        var serverPasswords = await FetchHostPasswordsAsync(url, token).ConfigureAwait(false);
        var hostResponse = ParseObject(await SyncRequestAsync(url + "/v1/hosts", "GET", token, null).ConfigureAwait(false));
        var profiles = hostResponse["hosts"] as JsonArray ?? new JsonArray();
        var profileList = profiles.OfType<JsonObject>().ToList();
        var profileById = profileList.Where(p => !Bool(p, "deleted"))
            .GroupBy(p => Text(p, "id"), StringComparer.OrdinalIgnoreCase)
            .ToDictionary(group => group.Key, group => group.First(), StringComparer.OrdinalIgnoreCase);
        var deletedProfileById = profileList.Where(p => Bool(p, "deleted"))
            .GroupBy(p => Text(p, "id"), StringComparer.OrdinalIgnoreCase)
            .ToDictionary(group => group.Key, group => group.First(), StringComparer.OrdinalIgnoreCase);
        var hosts = config["hosts"] as JsonArray ?? new JsonArray();
        var mergedHosts = new JsonArray();
        var matchedProfiles = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var initialDirsByHostId = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        var initialAgentsByHostId = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        var originalHostIds = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        var remappedHostIds = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        var syncedSessionsByHost = new Dictionary<string, JsonArray>(StringComparer.OrdinalIgnoreCase);
        var downloadedPasswords = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        var completedMutationIds = new HashSet<string>(StringComparer.Ordinal);

        foreach (var hostNode in hosts.OfType<JsonObject>())
        {
            var host = Clone(hostNode);
            var id = Text(host, "id");
            profileById.TryGetValue(id, out var remote);
            var isDirty = dirtyHosts.Contains(id);
            if (remote is null && !isDirty)
            {
                if (deletedProfileById.TryGetValue(id, out var tombstone))
                {
                    if (!profileById.TryGetValue(Text(tombstone, "canonical_id"), out remote)) continue;
                }
                else
                {
                    remote = FindLegacyHostProfile(host, profileById.Values);
                }
                if (remote is not null)
                {
                    var canonicalId = Text(remote, "id");
                    host["id"] = canonicalId;
                    originalHostIds[canonicalId] = id;
                    remappedHostIds[id] = canonicalId;
                    var dirtyWorkspaces = StringSet(config["dirty_workspaces"]);
                    if (dirtyWorkspaces.Remove(id))
                    {
                        dirtyWorkspaces.Add(canonicalId);
                        config["dirty_workspaces"] = JsonArrayFrom(dirtyWorkspaces);
                    }
                    var dirtyWorkspaceOrders = StringSet(config["dirty_workspace_orders"]);
                    if (dirtyWorkspaceOrders.Remove(id))
                    {
                        dirtyWorkspaceOrders.Add(canonicalId);
                        config["dirty_workspace_orders"] = JsonArrayFrom(dirtyWorkspaceOrders);
                    }
                    var workspaceRevs = GetObject(config, "workspace_sync_revisions");
                    var oldWorkspaceRevKey = username + ":" + id;
                    var newWorkspaceRevKey = username + ":" + canonicalId;
                    if (workspaceRevs.ContainsKey(oldWorkspaceRevKey))
                    {
                        workspaceRevs[newWorkspaceRevKey] = Math.Max(Int(workspaceRevs[newWorkspaceRevKey], 0), Int(workspaceRevs[oldWorkspaceRevKey], 0));
                        workspaceRevs.Remove(oldWorkspaceRevKey);
                    }
                }
            }
            if (remote is null || isDirty)
            {
                var profile = BuildHostProfile(host, config);
                using var saved = JsonDocument.Parse(await SyncRequestAsync(url + "/v1/hosts/" + Uri.EscapeDataString(id), "PUT", token, profile).ConfigureAwait(false));
                if (saved.RootElement.TryGetProperty("host", out var canonical) && canonical.TryGetProperty("id", out var canonicalId))
                {
                    var newId = canonicalId.GetString() ?? id;
                    if (newId != id)
                    {
                        host["id"] = newId;
                        originalHostIds[newId] = id;
                        remappedHostIds[id] = newId;
                        var dirtyWorkspaces = StringSet(config["dirty_workspaces"]);
                        if (dirtyWorkspaces.Remove(id))
                        {
                            dirtyWorkspaces.Add(newId);
                            config["dirty_workspaces"] = JsonArrayFrom(dirtyWorkspaces);
                        }
                        var dirtyWorkspaceOrders = StringSet(config["dirty_workspace_orders"]);
                        if (dirtyWorkspaceOrders.Remove(id))
                        {
                            dirtyWorkspaceOrders.Add(newId);
                            config["dirty_workspace_orders"] = JsonArrayFrom(dirtyWorkspaceOrders);
                        }
                        var workspaceRevs = GetObject(config, "workspace_sync_revisions");
                        var oldWorkspaceRevKey = username + ":" + id;
                        var newWorkspaceRevKey = username + ":" + newId;
                        if (workspaceRevs.ContainsKey(oldWorkspaceRevKey))
                        {
                            workspaceRevs[newWorkspaceRevKey] = Math.Max(Int(workspaceRevs[newWorkspaceRevKey], 0), Int(workspaceRevs[oldWorkspaceRevKey], 0));
                            workspaceRevs.Remove(oldWorkspaceRevKey);
                        }
                    }
                    remote = JsonNode.Parse(canonical.GetRawText()) as JsonObject;
                    dirtyHosts.Remove(id);
                }
            }
            if (remote is not null)
            {
                var remoteId = Text(remote, "id");
                matchedProfiles.Add(remoteId);
                if (!isDirty) ApplyHostProfile(host, remote, config);
            }
            var hostIdNow = Text(host, "id");
            if (mergedHosts.OfType<JsonObject>().Any(h => string.Equals(Text(h, "id"), hostIdNow, StringComparison.OrdinalIgnoreCase)))
                continue;
            var selectedAgentCommand = SelectedAgentCommand(host, config);
            initialAgentsByHostId[hostIdNow] = (host["agents"] as JsonArray ?? config["agents"] as JsonArray)?.ToJsonString() ?? "[]";
            initialDirsByHostId[hostIdNow] = (host["directories"] as JsonArray)?.ToJsonString() ?? "[]";
            host["agents"] = await SyncAgentsAsync(host, config, url, token, username, dirtyAgents.Contains(hostIdNow)).ConfigureAwait(false);
            SelectAgentCommand(host, selectedAgentCommand);
            dirtyAgents.Remove(hostIdNow);
            host["directories"] = await SyncWorkspacesAsync(host, config, url, token, username).ConfigureAwait(false);
            originalHostIds.TryGetValue(hostIdNow, out var originalIdForHost);
            var hostSessions = await SyncHostSessionsAsync(host, originalIdForHost, config, url, token, account, completedMutationIds).ConfigureAwait(false);
            if (hostSessions is not null) syncedSessionsByHost[hostIdNow] = hostSessions;
            await SyncHostCredentialAsync(url, token, host, originalIdForHost, dirtyCredentials, serverPasswords, downloadedPasswords).ConfigureAwait(false);
            mergedHosts.Add(host);
        }

        foreach (var profile in profileById.Values)
        {
            var id = Text(profile, "id");
            if (matchedProfiles.Contains(id) || mergedHosts.OfType<JsonObject>().Any(h => string.Equals(Text(h, "id"), id, StringComparison.OrdinalIgnoreCase))) continue;
            var host = new JsonObject();
            ApplyHostProfile(host, profile, config);
            var selectedAgentCommand = SelectedAgentCommand(host, config);
            initialAgentsByHostId[id] = (host["agents"] as JsonArray ?? config["agents"] as JsonArray)?.ToJsonString() ?? "[]";
            host["agents"] = await SyncAgentsAsync(host, config, url, token, username, dirtyAgents.Contains(id)).ConfigureAwait(false);
            SelectAgentCommand(host, selectedAgentCommand);
            dirtyAgents.Remove(id);
            host["directories"] = await SyncWorkspacesAsync(host, config, url, token, username).ConfigureAwait(false);
            var hostSessions = await SyncHostSessionsAsync(host, null, config, url, token, account, completedMutationIds).ConfigureAwait(false);
            if (hostSessions is not null) syncedSessionsByHost[id] = hostSessions;
            await SyncHostCredentialAsync(url, token, host, null, dirtyCredentials, serverPasswords, downloadedPasswords).ConfigureAwait(false);
            mergedHosts.Add(host);
        }

        var finalSynced = new JsonObject();
        var remappedJson = new JsonObject();
        config["dirty_agent_hosts"] = JsonArrayFrom(dirtyAgents);
        foreach (var pair in remappedHostIds) remappedJson[pair.Key] = pair.Value;

        if (_disposed || Dispatcher.HasShutdownStarted) return (finalSynced, remappedJson);

        await Dispatcher.InvokeAsync(() =>
        {
            if (_disposed) return;
            var latest = ConfigStore.Load();
            if (Bool(latest, "offline_mode") || SyncServiceUrl(latest) != url || Text(latest, "sync_token") != token)
                throw new InvalidOperationException("同步账号已更改，请重新同步。");
            if (initialHostSettings != HostSettingsSnapshot(latest))
                throw new InvalidOperationException("本次同步期间主机设置已更改，已保留本机设置。");
            var localHosts = (latest["hosts"] as JsonArray ?? new JsonArray()).OfType<JsonObject>().ToList();
            var latestDirtyWorkspaces = StringSet(latest["dirty_workspaces"]);
            var pushedDirtyWorkspaces = StringSet(config["dirty_workspaces"]);
            var latestDirtyWorkspaceOrders = StringSet(latest["dirty_workspace_orders"]);
            var pushedDirtyWorkspaceOrders = StringSet(config["dirty_workspace_orders"]);
            var latestDirtyAgents = StringSet(latest["dirty_agent_hosts"]);
            var pushedDirtyAgents = StringSet(config["dirty_agent_hosts"]);
            foreach (var host in mergedHosts.OfType<JsonObject>())
            {
                var id = Text(host, "id");
                var local = localHosts.FirstOrDefault(item => Text(item, "id") == id);
                if (local is null && originalHostIds.TryGetValue(id, out var originalId))
                {
                    local = localHosts.FirstOrDefault(item => Text(item, "id") == originalId);
                    if (Text(latest, "current_host_id") == originalId) latest["current_host_id"] = id;
                    if (Text(latest, "default_host_id") == originalId) latest["default_host_id"] = id;
                }
                var latestDirsJson = (local?["directories"] as JsonArray)?.ToJsonString() ?? "[]";
                var modifiedInFlight = local is not null && latestDirtyWorkspaces.Contains(id)
                    && (!initialDirsByHostId.TryGetValue(id, out var initialDirsJson) || latestDirsJson != initialDirsJson);
                if (modifiedInFlight)
                {
                    if (local!["directories"] is JsonArray localDirs) host["directories"] = localDirs.DeepClone();
                    pushedDirtyWorkspaces.Add(id);
                    if (latestDirtyWorkspaceOrders.Contains(id)) pushedDirtyWorkspaceOrders.Add(id);
                }
                var latestAgentsJson = (local?["agents"] as JsonArray)?.ToJsonString() ?? "[]";
                var agentsModifiedInFlight = local is not null && latestDirtyAgents.Contains(id)
                    && (!initialAgentsByHostId.TryGetValue(id, out var initialAgentsJson) || latestAgentsJson != initialAgentsJson);
                if (agentsModifiedInFlight)
                {
                    if (local!["agents"] is JsonArray localAgents) host["agents"] = localAgents.DeepClone();
                    pushedDirtyAgents.Add(id);
                }
                // A password can be saved or cleared while the sync requests are running.
                host.Remove("credential_id");
                if (local?["credential_id"] is { } reference) host["credential_id"] = reference.DeepClone();
                var latestDirtyCreds = StringSet(latest["dirty_host_credentials"]);
                if (downloadedPasswords.TryGetValue(id, out var serverPassword) && !latestDirtyCreds.Contains(id))
                {
                    var currentLocalPassword = ReadHostPassword(Text(host, "credential_id"), Text(host, "username"));
                    if (currentLocalPassword.Length == 0 && serverPassword.Length > 0)
                    {
                        var credId = Text(host, "credential_id");
                        if (credId.Length == 0) credId = id;
                        CredentialStore.Write("RemoteDevTerminal:host:" + credId, Text(host, "username"), serverPassword);
                        host["credential_id"] = credId;
                    }
                }
            }
            var remainingDirtyCreds = StringSet(latest["dirty_host_credentials"]);
            remainingDirtyCreds.IntersectWith(dirtyCredentials);
            latest["dirty_host_credentials"] = JsonArrayFrom(remainingDirtyCreds);
            var filteredPending = FilterPendingSessionSync(latest["pending_session_sync"] as JsonArray, completedMutationIds, remappedHostIds);
            var latestShared = new JsonObject();
            foreach (var host in mergedHosts.OfType<JsonObject>())
            {
                var hostId = Text(host, "id");
                var hostUser = Text(host, "username");
                if (!syncedSessionsByHost.TryGetValue(hostId, out var pulled)) continue;
                var remainingForHost = PendingMutationsForHost(filteredPending, account, hostId, hostUser, null);
                var merged = MergeSessionSyncItems(pulled, remainingForHost);
                latestShared[hostId] = merged;
                finalSynced[hostId] = merged.DeepClone();
            }
            latest["hosts"] = mergedHosts;
            latest["agents_dirty"] = false;
            latest["sync_username"] = username;
            latest["sync_is_admin"] = config["sync_is_admin"]?.DeepClone();
            latest["dirty_host_profiles"] = JsonArrayFrom(dirtyHosts);
            latest["deleted_host_profiles"] = new JsonArray();
            latest["dirty_workspaces"] = JsonArrayFrom(pushedDirtyWorkspaces);
            latest["dirty_workspace_orders"] = JsonArrayFrom(pushedDirtyWorkspaceOrders);
            latest["dirty_agent_hosts"] = JsonArrayFrom(pushedDirtyAgents);
            latest["workspace_sync_revisions"] = config["workspace_sync_revisions"]?.DeepClone() ?? new JsonObject();
            latest["agent_sync_revisions"] = config["agent_sync_revisions"]?.DeepClone() ?? new JsonObject();
            latest["pending_session_sync"] = filteredPending;
            latest["shared_sessions"] = latestShared;
            ConfigStore.Save(latest);
        }).Task.ConfigureAwait(false);
        _ = SyncOperationLogsAsync(url, token);
        return (finalSynced, remappedJson);
    }

    private static async Task<Dictionary<string, string>> FetchHostPasswordsAsync(string url, string token)
    {
        var result = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        try
        {
            var data = ParseObject(await SyncRequestAsync(url + "/v1/hosts/ssh-passwords", "GET", token, null).ConfigureAwait(false));
            if (data["passwords"] is JsonObject map)
            {
                foreach (var entry in map)
                {
                    if (entry.Value?.GetValue<string>() is { Length: > 0 } value)
                        result[entry.Key] = value;
                }
            }
        }
        catch (SyncHttpException ex) when (ex.StatusCode is 404 or 405) { }
        catch { }
        return result;
    }

    private static async Task SyncHostCredentialAsync(string url, string token, JsonObject host, string? originalId,
        HashSet<string> dirtyCredentials, Dictionary<string, string> serverPasswords, Dictionary<string, string> downloadedPasswords)
    {
        var hostId = Text(host, "id");
        if (hostId.Length == 0) return;
        var localPassword = ReadHostPassword(Text(host, "credential_id"), Text(host, "username"));
        var dirty = dirtyCredentials.Contains(hostId) || (originalId is not null && dirtyCredentials.Contains(originalId));
        serverPasswords.TryGetValue(hostId, out var serverPassword);
        if (dirty || (localPassword.Length > 0 && string.IsNullOrEmpty(serverPassword)))
        {
            try
            {
                await SyncRequestAsync(url + "/v1/hosts/" + Uri.EscapeDataString(hostId) + "/ssh-password",
                    "PUT", token, new { password = localPassword }).ConfigureAwait(false);
                dirtyCredentials.Remove(hostId);
                if (originalId is not null) dirtyCredentials.Remove(originalId);
            }
            catch (SyncHttpException ex) when (ex.StatusCode is 404 or 405)
            {
                dirtyCredentials.Remove(hostId);
                if (originalId is not null) dirtyCredentials.Remove(originalId);
            }
            catch { }
        }
        else if (!string.IsNullOrEmpty(serverPassword) && localPassword.Length == 0)
        {
            downloadedPasswords[hostId] = serverPassword;
        }
    }

    private static JsonArray FilterOperationLogs(JsonArray? logs, string account, int limit = 200)
    {
        var target = account.Trim().ToLowerInvariant();
        var filtered = new JsonArray();
        if (logs is null) return filtered;
        foreach (var item in logs.OfType<JsonObject>()
            .Where(item => string.Equals(Text(item, "account").Trim().ToLowerInvariant(), target, StringComparison.Ordinal))
            .OrderByDescending(item => item["created_at"]?.GetValue<long>() ?? 0L)
            .Take(limit))
        {
            filtered.Add(Clone(item));
        }
        return filtered;
    }

    private static JsonArray MergeOperationLogs(JsonArray? localLogs, JsonArray? remoteLogs, int limit = 500, string? remoteAccount = null)
    {
        var byId = new Dictionary<string, JsonObject>(StringComparer.Ordinal);
        if (localLogs is not null)
        {
            foreach (var item in localLogs.OfType<JsonObject>())
            {
                var id = Text(item, "id");
                if (id.Length > 0) byId[id] = Clone(item);
            }
        }
        if (remoteLogs is not null)
        {
            var normalizedAccount = remoteAccount?.Trim().ToLowerInvariant();
            foreach (var item in remoteLogs.OfType<JsonObject>())
            {
                var id = Text(item, "id");
                if (id.Length == 0) continue;
                var clone = Clone(item);
                if (normalizedAccount is not null) clone["account"] = normalizedAccount;
                byId[id] = clone;
            }
        }
        var sorted = byId.Values
            .OrderByDescending(item => item["created_at"]?.GetValue<long>() ?? 0L)
            .Take(limit);
        var result = new JsonArray();
        foreach (var item in sorted) result.Add(item);
        return result;
    }

    private async Task RecordOperationLogAsync(JsonElement message)
    {
        if (!message.TryGetProperty("entry", out var entryEl) || entryEl.ValueKind != JsonValueKind.Object) return;
        var entry = JsonNode.Parse(entryEl.GetRawText()) as JsonObject;
        if (entry is null) return;
        var config = ConfigStore.Load();
        var account = Text(config, "sync_username").Trim().ToLowerInvariant();
        entry["account"] = account;
        var merged = MergeOperationLogs(config["operation_logs"] as JsonArray, new JsonArray { Clone(entry) });
        config["operation_logs"] = merged;
        ConfigStore.Save(config);
        Send(new { type = "operation-logs", logs = FilterOperationLogs(merged, account) });

        var url = Text(config, "sync_url").TrimEnd('/');
        var token = Text(config, "sync_token");
        if (!Bool(config, "offline_mode") && url.Length > 0 && token.Length > 0)
        {
            try
            {
                var body = new JsonObject { ["logs"] = new JsonArray { Clone(entry) } };
                var response = ParseObject(await SyncRequestAsync(url + "/v1/operation-logs", "POST", token, body).ConfigureAwait(false));
                var remote = response["logs"] as JsonArray;
                await Dispatcher.InvokeAsync(() =>
                {
                    if (_disposed) return;
                    var latest = ConfigStore.Load();
                    var latestAccount = Text(latest, "sync_username").Trim().ToLowerInvariant();
                    var finalLogs = MergeOperationLogs(latest["operation_logs"] as JsonArray, remote, 500, account);
                    latest["operation_logs"] = finalLogs;
                    ConfigStore.Save(latest);
                    Send(new { type = "operation-logs", logs = FilterOperationLogs(finalLogs, latestAccount) });
                }).Task.ConfigureAwait(false);
            }
            catch { }
        }
    }

    private static ProcessStartInfo CreateLocalAgentCommandStartInfo(string executable, string arguments)
    {
        var commandProcessor = Environment.GetEnvironmentVariable("ComSpec");
        if (string.IsNullOrWhiteSpace(commandProcessor)) commandProcessor = "cmd.exe";
        var executableName = executable.Trim().Trim('"');
        return new ProcessStartInfo(commandProcessor)
        {
            Arguments = "/d /s /c \"\"" + executableName + "\" " + arguments + "\"",
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardInput = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            StandardOutputEncoding = Encoding.UTF8,
            StandardErrorEncoding = Encoding.UTF8,
            WorkingDirectory = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile)
        };
    }

    private Task SyncOperationLogsActionAsync()
    {
        var config = ConfigStore.Load();
        var account = Text(config, "sync_username").Trim().ToLowerInvariant();
        var url = Text(config, "sync_url").TrimEnd('/');
        var token = Text(config, "sync_token");
        if (Bool(config, "offline_mode") || url.Length == 0 || token.Length == 0)
        {
            Send(new { type = "operation-logs", logs = FilterOperationLogs(config["operation_logs"] as JsonArray, account) });
            return Task.CompletedTask;
        }
        return SyncOperationLogsAsync(url, token);
    }

    private async Task SyncOperationLogsAsync(string url, string token)
    {
        try
        {
            var config = ConfigStore.Load();
            var account = Text(config, "sync_username").Trim().ToLowerInvariant();
            var local = FilterOperationLogs(config["operation_logs"] as JsonArray, account);
            JsonObject response;
            if (local.Count > 0)
            {
                var slice = new JsonArray();
                foreach (var item in local.OfType<JsonObject>().Take(50)) slice.Add(Clone(item));
                response = ParseObject(await SyncRequestAsync(url + "/v1/operation-logs", "POST", token, new JsonObject { ["logs"] = slice }).ConfigureAwait(false));
            }
            else
            {
                response = ParseObject(await SyncRequestAsync(url + "/v1/operation-logs?limit=200", "GET", token, null).ConfigureAwait(false));
            }
            var remote = response["logs"] as JsonArray;
            await Dispatcher.InvokeAsync(() =>
            {
                if (_disposed) return;
                var latest = ConfigStore.Load();
                var latestAccount = Text(latest, "sync_username").Trim().ToLowerInvariant();
                var merged = MergeOperationLogs(latest["operation_logs"] as JsonArray, remote, 500, account);
                latest["operation_logs"] = merged;
                ConfigStore.Save(latest);
                Send(new { type = "operation-logs", logs = FilterOperationLogs(merged, latestAccount) });
            }).Task.ConfigureAwait(false);
        }
        catch { }
    }

    private static async Task<JsonArray?> SyncHostSessionsAsync(
        JsonObject host,
        string? originalHostId,
        JsonObject config,
        string url,
        string token,
        string account,
        HashSet<string> completedMutationIds)
    {
        var hostId = Text(host, "id");
        var hostUser = Text(host, "username");
        if (hostId.Length == 0 || hostUser.Length == 0) return null;
        var sharedUrl = url + "/v1/hosts/" + Uri.EscapeDataString(hostId) + "/users/" + Uri.EscapeDataString(hostUser) + "/sessions";
        var sessionData = ParseObject(await SyncRequestAsync(sharedUrl, "GET", token, null).ConfigureAwait(false));
        var remoteItems = sessionData["sessions"] as JsonArray ?? new JsonArray();
        var pending = PendingMutationsForHost(config["pending_session_sync"] as JsonArray, account, hostId, hostUser, originalHostId);
        var applicable = new List<JsonObject>();
        foreach (var mutation in pending)
        {
            var result = await PushSessionMutationAsync(url, token, hostId, hostUser, mutation).ConfigureAwait(false);
            if (result != SessionMutationResult.Retry)
            {
                var mutationId = Text(mutation, "mutation_id");
                if (mutationId.Length > 0) completedMutationIds.Add(mutationId);
            }
            if (result != SessionMutationResult.Rejected) applicable.Add(mutation);
        }
        return MergeSessionSyncItems(remoteItems, applicable);
    }

    private async Task<JsonArray> SyncWorkspacesAsync(JsonObject host, JsonObject config, string url, string token, string username)
    {
        var hostId = Text(host, "id");
        var path = url + "/v1/workspaces/" + Uri.EscapeDataString(hostId);
        var remote = ParseObject(await SyncRequestAsync(path, "GET", token, null).ConfigureAwait(false));
        var revision = Int(remote["revision"], 0);
        var identity = username.Trim().ToLowerInvariant() + ":" + hostId.ToLowerInvariant();
        var legacyIdentity = username + ":" + hostId;
        var revisions = GetObject(config, "workspace_sync_revisions");
        var local = new JsonArray();
        var localIds = new HashSet<string>(StringComparer.Ordinal);
        foreach (var directory in (host["directories"] as JsonArray ?? new JsonArray()).OfType<JsonObject>())
        {
            var itemId = Hash(Text(directory, "path"));
            var item = new JsonObject
            {
                ["id"] = itemId,
                ["name"] = Text(directory, "name"),
                ["path"] = Text(directory, "path"),
                ["icon"] = Text(directory, "icon") is { Length: > 0 } icon ? icon : "📁"
            };
            if (item["name"]?.ToString().Length > 0 && item["path"]?.ToString().StartsWith("/") == true)
            {
                local.Add(item);
                localIds.Add(itemId);
            }
        }
        var orderChanged = StringSet(config["dirty_workspace_orders"]).Contains(hostId);
        var isDirty = StringSet(config["dirty_workspaces"]).Contains(hostId) || orderChanged;
        var storedRevision = revisions.ContainsKey(identity)
            ? Int(revisions[identity], 0)
            : (revisions.ContainsKey(legacyIdentity) ? Int(revisions[legacyIdentity], 0) : 0);
        int baseRevision;
        if (storedRevision > 0)
        {
            baseRevision = storedRevision;
        }
        else if (!Bool(remote, "configured"))
        {
            baseRevision = 0;
        }
        else if (isDirty)
        {
            baseRevision = revision;
        }
        else
        {
            var remoteIds = (remote["workspaces"] as JsonArray ?? new JsonArray()).OfType<JsonObject>()
                .Select(item => Text(item, "id"))
                .Where(id => id.Length > 0);
            baseRevision = remoteIds.All(localIds.Contains) ? revision : 0;
        }
        var shouldPush = !Bool(remote, "configured") || isDirty;
        JsonArray result;
        if (shouldPush)
        {
            var requestBody = new JsonObject
            {
                ["workspaces"] = local,
                ["base_revision"] = baseRevision,
                ["order_changed"] = orderChanged
            };
            JsonObject? response = null;
            for (var attempt = 0; attempt < 3; attempt++)
            {
                try { response = ParseObject(await SyncRequestAsync(path, "PUT", token, requestBody).ConfigureAwait(false)); break; }
                catch (SyncHttpException ex) when (ex.StatusCode == 409 && ex.Revision.HasValue && attempt < 2) { requestBody["base_revision"] = ex.Revision.Value; }
            }
            if (response is null) throw new InvalidOperationException("工作区同步冲突，请稍后重试。");
            result = response["workspaces"] as JsonArray ?? local;
            revision = Int(response["revision"], revision);
            var dirty = StringSet(config["dirty_workspaces"]); dirty.Remove(hostId); config["dirty_workspaces"] = JsonArrayFrom(dirty);
            var dirtyOrders = StringSet(config["dirty_workspace_orders"]); dirtyOrders.Remove(hostId); config["dirty_workspace_orders"] = JsonArrayFrom(dirtyOrders);
        }
        else result = remote["workspaces"] as JsonArray ?? new JsonArray();
        revisions[identity] = revision;
        var normalized = new JsonArray();
        foreach (var item in result.OfType<JsonObject>()) normalized.Add(new JsonObject
        {
            ["id"] = Text(item, "id"), ["name"] = Text(item, "name"), ["path"] = Text(item, "path"), ["icon"] = Text(item, "icon")
        });
        return normalized;
    }

    private async Task<JsonArray> SyncAgentsAsync(JsonObject host, JsonObject config, string url, string token, string username, bool dirty)
    {
        var hostId = Text(host, "id");
        var path = "/v1/agents/" + Uri.EscapeDataString(hostId);
        var identity = username.Trim().ToLowerInvariant() + ":" + hostId.ToLowerInvariant();
        var revisions = GetObject(config, "agent_sync_revisions");
        var hasRevision = revisions.ContainsKey(identity);
        var remote = ParseObject(await SyncRequestAsync(url + path, "GET", token, null).ConfigureAwait(false));
        var revision = Int(remote["revision"], 0);
        var local = NormalizeAgentList(host["agents"] as JsonArray ?? config["agents"] as JsonArray ?? new JsonArray());
        var legacyImported = false;
        if (!Bool(remote, "configured") && !hasRevision)
        {
            var legacy = ParseObject(await SyncRequestAsync(url + "/v1/agents/account", "GET", token, null).ConfigureAwait(false));
            if (Bool(legacy, "configured") && !dirty)
            {
                local = NormalizeAgentList(legacy["agents"] as JsonArray ?? new JsonArray());
                legacyImported = true;
            }
        }

        JsonArray result;
        if (!Bool(remote, "configured") || dirty || legacyImported)
        {
            var body = new JsonObject { ["agents"] = local.DeepClone(), ["base_revision"] = revision };
            JsonObject? response = null;
            for (var attempt = 0; attempt < 3; attempt++)
            {
                try { response = ParseObject(await SyncRequestAsync(url + path, "PUT", token, body).ConfigureAwait(false)); break; }
                catch (SyncHttpException ex) when (ex.StatusCode == 409 && ex.Revision.HasValue && attempt < 2) { body["base_revision"] = ex.Revision.Value; }
            }
            if (response is null) throw new InvalidOperationException("Agent 同步冲突，请稍后重试。");
            result = response["agents"] as JsonArray ?? local;
            revision = Int(response["revision"], revision);
        }
        else result = remote["agents"] as JsonArray ?? new JsonArray();
        revisions[identity] = revision;
        return NormalizeAgentList(result);
    }

    private static JsonArray NormalizeAgentList(JsonArray agents)
    {
        var normalized = new JsonArray();
        foreach (var agent in agents.OfType<JsonObject>())
        {
            var name = Text(agent, "name");
            var command = Text(agent, "command");
            if (name.Length == 0 || command.Length == 0) continue;
            normalized.Add(new JsonObject
            {
                ["id"] = Text(agent, "id") is { Length: > 0 } id ? id : Hash(command),
                ["name"] = name,
                ["command"] = command,
                ["icon"] = Text(agent, "icon") is { Length: > 0 } icon ? icon : "✳"
            });
        }
        return normalized;
    }

    private static string SelectedAgentCommand(JsonObject host, JsonObject config)
    {
        var agents = host["agents"] as JsonArray ?? config["agents"] as JsonArray ?? new JsonArray();
        var selected = Int(host["selected_agent"], 0);
        return selected >= 0 && selected < agents.Count ? Text(agents[selected] as JsonObject ?? new JsonObject(), "command") : "";
    }

    private static void SelectAgentCommand(JsonObject host, string command)
    {
        var agents = host["agents"] as JsonArray ?? new JsonArray();
        var index = agents.OfType<JsonObject>().ToList().FindIndex(agent => Text(agent, "command") == command);
        host["selected_agent"] = index >= 0 ? index : Math.Max(0, Math.Min(Int(host["selected_agent"], 0), Math.Max(0, agents.Count - 1)));
    }

    private static string HostSettingsSnapshot(JsonObject config)
    {
        var hosts = (config["hosts"] as JsonArray ?? new JsonArray()).OfType<JsonObject>();
        var keys = new[] { "id", "name", "username", "lan_address", "lan_port", "external_address",
            "external_port", "legacy_address", "address", "port", "sync_id", "icon", "selected_agent" };
        return JsonSerializer.Serialize(new
        {
            Hosts = hosts.Select(host => keys.Select(key => host[key]?.ToString() ?? "").ToArray()).ToArray(),
            Dirty = StringSet(config["dirty_host_profiles"]).OrderBy(id => id, StringComparer.Ordinal).ToArray(),
            Deleted = StringSet(config["deleted_host_profiles"]).OrderBy(id => id, StringComparer.Ordinal).ToArray()
        });
    }

    private static JsonObject BuildHostProfile(JsonObject host, JsonObject config)
    {
        var agents = host["agents"] as JsonArray ?? config["agents"] as JsonArray ?? new JsonArray();
        var selected = Math.Max(0, Math.Min(Int(host["selected_agent"], 0), Math.Max(0, agents.Count - 1)));
        var command = agents.Count > 0 ? Text(agents[selected] as JsonObject ?? new JsonObject(), "command") : "";
        var ((lan, lanPort), (external, externalPort)) = ConfiguredSshEndpoints(JsonSerializer.SerializeToElement(host));
        var port = lan.Length > 0 ? lanPort : externalPort;
        if ((lan.Length == 0 && external.Length == 0) || port == 0 || (external.Length > 0 && externalPort == 0))
            throw new InvalidDataException("每个已填写的 SSH 地址都必须配置 1 到 65535 之间的端口。");
        return new JsonObject
        {
            ["id"] = Text(host, "id"), ["name"] = Text(host, "name"), ["lan_address"] = lan, ["external_address"] = external,
            ["lan_port"] = lan.Length > 0 ? lanPort : port, ["external_port"] = external.Length > 0 ? externalPort : port,
            ["port"] = port, ["username"] = Text(host, "username"), ["icon"] = Text(host, "icon") is { Length: > 0 } icon ? icon : "⌘",
            ["selected_agent_command"] = command, ["legacy_keys"] = JsonArrayFrom(LegacyHostKeys(host))
        };
    }

    private static IEnumerable<string> LegacyHostKeys(JsonObject host)
    {
        var syncId = Text(host, "sync_id").Trim();
        if (syncId.Length > 0) yield return Hash("manual:" + syncId);
        var fingerprint = Text(host, "_sync_fingerprint");
        if (fingerprint.Length > 0) yield return Hash(fingerprint);
        var ((lan, _), (external, _)) = ConfiguredSshEndpoints(JsonSerializer.SerializeToElement(host));
        foreach (var address in new[] { Text(host, "legacy_address"), Text(host, "address"), lan, external }.Where(value => value.Length > 0).Distinct(StringComparer.OrdinalIgnoreCase))
            yield return Hash(address.ToLowerInvariant());
    }

    private static JsonObject? FindLegacyHostProfile(JsonObject host, IEnumerable<JsonObject> profiles)
    {
        var keys = new HashSet<string>(LegacyHostKeys(host), StringComparer.Ordinal);
        var localEndpoints = SshCandidates(JsonSerializer.SerializeToElement(host));
        var matches = profiles.Where(profile =>
            string.Equals(Text(profile, "username"), Text(host, "username"), StringComparison.OrdinalIgnoreCase)
            && keys.Overlaps(StringSet(profile["legacy_keys"]))
            && SshCandidates(JsonSerializer.SerializeToElement(profile)).Any(remote => localEndpoints.Any(local =>
                string.Equals(local.Address, remote.Address, StringComparison.OrdinalIgnoreCase) && local.Port == remote.Port)))
            .Take(2).ToArray();
        return matches.Length == 1 ? matches[0] : null;
    }

    private static void ApplyHostProfile(JsonObject host, JsonObject profile, JsonObject config)
    {
        host["legacy_address"] ??= Text(host, "address");
        foreach (var key in new[] { "id", "name", "lan_address", "external_address", "lan_port", "external_port", "port", "username", "icon" })
            if (profile[key] is not null) host[key] = profile[key]!.DeepClone();
        host["address"] = Text(host, "external_address") is { Length: > 0 } external ? external : Text(host, "lan_address");
        var command = Text(profile, "selected_agent_command");
        var agents = host["agents"] as JsonArray ?? config["agents"] as JsonArray ?? new JsonArray();
        var index = agents.OfType<JsonObject>().ToList().FindIndex(a => Text(a, "command") == command);
        if (index >= 0) host["selected_agent"] = index;
        host["directories"] ??= new JsonArray();
    }

    private void HandleSessionSyncMessage(JsonElement message)
    {
        var config = ConfigStore.Load();
        if (Bool(config, "offline_mode")) return;
        if (!message.TryGetProperty("host", out var hostProp) || hostProp.ValueKind != JsonValueKind.Object) return;
        var hostId = Text(hostProp, "id");
        var username = Text(hostProp, "username");
        var method = Text(message, "method");
        var sessionId = Text(message, "id");
        if (sessionId.Length == 0 && message.TryGetProperty("item", out var itemProp) && itemProp.ValueKind == JsonValueKind.Object)
            sessionId = Text(itemProp, "id");
        sessionId = sessionId.Replace("-", "").ToLowerInvariant();
        if (hostId.Length == 0 || username.Length == 0 || sessionId.Length == 0 || (method != "PUT" && method != "DELETE"))
            return;

        JsonObject? item = null;
        if (method == "PUT")
        {
            if (!message.TryGetProperty("item", out var itemEl) || itemEl.ValueKind != JsonValueKind.Object) return;
            item = JsonNode.Parse(itemEl.GetRawText()) as JsonObject;
            if (item is null) return;
            item["id"] = sessionId;
        }

        var account = Text(config, "sync_username").Trim().ToLowerInvariant();
        var entry = new JsonObject
        {
            ["mutation_id"] = Guid.NewGuid().ToString("N"),
            ["account"] = account,
            ["host_id"] = hostId,
            ["username"] = username,
            ["session_id"] = sessionId,
            ["method"] = method,
            ["item"] = item
        };

        var pending = config["pending_session_sync"] as JsonArray ?? new JsonArray();
        var updated = new JsonArray();
        foreach (var existing in pending.OfType<JsonObject>())
        {
            var sameTarget = string.Equals(Text(existing, "host_id"), hostId, StringComparison.OrdinalIgnoreCase) &&
                             string.Equals(Text(existing, "username"), username, StringComparison.Ordinal) &&
                             string.Equals(Text(existing, "session_id"), sessionId, StringComparison.Ordinal) &&
                             string.Equals(Text(existing, "account").Trim().ToLowerInvariant(), account, StringComparison.Ordinal);
            if (!sameTarget) updated.Add(Clone(existing));
        }
        updated.Add(entry);
        config["pending_session_sync"] = updated;
        ConfigStore.Save(config);
        _ = FlushPendingSessionSyncAsync();
    }

    private async Task FlushPendingSessionSyncAsync()
    {
        if (_disposed) return;
        await _syncLock.WaitAsync().ConfigureAwait(false);
        try
        {
            if (_disposed || Dispatcher.HasShutdownStarted) return;
            string url = "", token = "", account = "";
            var toPush = new List<JsonObject>();
            await Dispatcher.InvokeAsync(() =>
            {
                if (_disposed) return;
                var config = ConfigStore.Load();
                if (Bool(config, "offline_mode")) return;
                url = Text(config, "sync_url").TrimEnd('/');
                token = Text(config, "sync_token");
                account = Text(config, "sync_username").Trim().ToLowerInvariant();
                if (url.Length == 0 || token.Length == 0) return;
                foreach (var entry in (config["pending_session_sync"] as JsonArray ?? new JsonArray()).OfType<JsonObject>())
                {
                    var entryAccount = Text(entry, "account").Trim().ToLowerInvariant();
                    if (entryAccount.Length == 0 || entryAccount == account) toPush.Add(Clone(entry));
                }
            }).Task.ConfigureAwait(false);

            if (url.Length == 0 || token.Length == 0 || toPush.Count == 0) return;
            var completedIds = new HashSet<string>(StringComparer.Ordinal);
            foreach (var mutation in toPush)
            {
                var result = await PushSessionMutationAsync(url, token, Text(mutation, "host_id"), Text(mutation, "username"), mutation).ConfigureAwait(false);
                if (result != SessionMutationResult.Retry)
                {
                    var mutationId = Text(mutation, "mutation_id");
                    if (mutationId.Length > 0) completedIds.Add(mutationId);
                }
            }
            if (completedIds.Count == 0 || _disposed || Dispatcher.HasShutdownStarted) return;
            await Dispatcher.InvokeAsync(() =>
            {
                if (_disposed) return;
                var latest = ConfigStore.Load();
                latest["pending_session_sync"] = FilterPendingSessionSync(latest["pending_session_sync"] as JsonArray, completedIds, null);
                ConfigStore.Save(latest);
            }).Task.ConfigureAwait(false);
        }
        catch (OperationCanceledException) when (_disposed || Dispatcher.HasShutdownStarted) { }
        catch { }
        finally { _syncLock.Release(); }
    }

    private enum SessionMutationResult { Applied, Rejected, Retry }

    private static async Task<SessionMutationResult> PushSessionMutationAsync(string url, string token, string hostId, string username, JsonObject mutation)
    {
        var sessionId = Text(mutation, "session_id").Replace("-", "").ToLowerInvariant();
        var method = Text(mutation, "method");
        if (hostId.Length == 0 || username.Length == 0 || sessionId.Length == 0) return SessionMutationResult.Rejected;
        var endpoint = url + "/v1/hosts/" + Uri.EscapeDataString(hostId) + "/users/" + Uri.EscapeDataString(username) + "/sessions/" + Uri.EscapeDataString(sessionId);
        try
        {
            if (method == "PUT")
            {
                if (mutation["item"] is not JsonObject item) return SessionMutationResult.Rejected;
                var payload = Clone(item);
                payload["id"] = sessionId;
                await SyncRequestAsync(endpoint, "PUT", token, payload).ConfigureAwait(false);
                return SessionMutationResult.Applied;
            }
            if (method == "DELETE")
            {
                await SyncRequestAsync(endpoint, "DELETE", token, null).ConfigureAwait(false);
                return SessionMutationResult.Applied;
            }
            return SessionMutationResult.Rejected;
        }
        catch (SyncHttpException ex) when (ex.StatusCode is 400 or 404)
        {
            return SessionMutationResult.Rejected;
        }
        catch (SyncHttpException ex) when (ex.StatusCode == 401)
        {
            throw;
        }
        catch
        {
            return SessionMutationResult.Retry;
        }
    }

    private static List<JsonObject> PendingMutationsForHost(
        JsonArray? pending,
        string account,
        string hostId,
        string username,
        string? originalHostId)
    {
        var items = new List<JsonObject>();
        if (pending is null) return items;
        foreach (var entry in pending.OfType<JsonObject>())
        {
            var entryAccount = Text(entry, "account").Trim().ToLowerInvariant();
            if (entryAccount.Length > 0 && entryAccount != account) continue;
            var entryHostId = Text(entry, "host_id");
            var matchesHost = string.Equals(entryHostId, hostId, StringComparison.OrdinalIgnoreCase) ||
                              (originalHostId is not null && string.Equals(entryHostId, originalHostId, StringComparison.OrdinalIgnoreCase));
            if (matchesHost && string.Equals(Text(entry, "username"), username, StringComparison.Ordinal))
                items.Add(Clone(entry));
        }
        return items;
    }

    private static JsonArray FilterPendingSessionSync(
        JsonArray? pending,
        HashSet<string> completedMutationIds,
        Dictionary<string, string>? remappedHostIds)
    {
        var result = new JsonArray();
        if (pending is null) return result;
        foreach (var entry in pending.OfType<JsonObject>())
        {
            var mutationId = Text(entry, "mutation_id");
            if (mutationId.Length > 0 && completedMutationIds.Contains(mutationId)) continue;
            var copy = Clone(entry);
            var hostId = Text(copy, "host_id");
            if (remappedHostIds is not null && remappedHostIds.TryGetValue(hostId, out var canonicalId))
                copy["host_id"] = canonicalId;
            result.Add(copy);
        }
        return result;
    }

    private static JsonArray MergeSessionSyncItems(JsonArray remoteItems, IEnumerable<JsonObject> mutations)
    {
        var merged = new List<(string Id, JsonObject Item)>();
        void UpsertById(string id, JsonObject item)
        {
            for (var i = 0; i < merged.Count; i++)
            {
                if (string.Equals(merged[i].Id, id, StringComparison.Ordinal))
                {
                    merged[i] = (id, Clone(item));
                    return;
                }
            }
            merged.Add((id, Clone(item)));
        }
        foreach (var item in remoteItems.OfType<JsonObject>())
        {
            var id = Text(item, "id").Replace("-", "").ToLowerInvariant();
            if (id.Length > 0) UpsertById(id, item);
        }
        foreach (var mutation in mutations)
        {
            var sessionId = Text(mutation, "session_id").Replace("-", "").ToLowerInvariant();
            if (sessionId.Length == 0) continue;
            var method = Text(mutation, "method");
            if (method == "DELETE")
                merged.RemoveAll(entry => string.Equals(entry.Id, sessionId, StringComparison.Ordinal));
            else if (method == "PUT" && mutation["item"] is JsonObject item)
                UpsertById(sessionId, item);
        }
        var byWorkspace = new List<(string Key, JsonObject Item)>();
        foreach (var (id, item) in merged)
        {
            var dirPath = Text(item, "directory_path");
            var cmd = Text(item, "agent_command");
            var wsKey = dirPath.Length > 0 && cmd.Length > 0 ? "ws:" + dirPath + "\0" + cmd : "id:" + id;
            byWorkspace.RemoveAll(entry => string.Equals(entry.Key, wsKey, StringComparison.Ordinal));
            byWorkspace.Add((wsKey, item));
        }
        var result = new JsonArray();
        foreach (var (_, item) in byWorkspace) result.Add(Clone(item));
        return result;
    }

    private async Task DeleteHostProfileAsync(string hostId)
    {
        try { var config = ConfigStore.Load(); var url = Text(config, "sync_url").TrimEnd('/'); var token = Text(config, "sync_token"); if (!Bool(config, "offline_mode") && url.Length > 0 && token.Length > 0) await SyncRequestAsync(url + "/v1/hosts/" + Uri.EscapeDataString(hostId), "DELETE", token, null).ConfigureAwait(false); }
        catch { }
    }

    private async Task GetAdminUsersAsync()
    {
        try
        {
            var config = ConfigStore.Load(); if (!Bool(config, "sync_is_admin")) throw new InvalidOperationException("当前同步账号不是管理员。");
            var data = ParseObject(await SyncRequestAsync(Text(config, "sync_url").TrimEnd('/') + "/v1/admin/users", "GET", Text(config, "sync_token"), null).ConfigureAwait(false));
            Dispatcher.BeginInvoke(() => Send(new { type = "admin-users", users = data["users"] }));
        }
        catch (Exception ex) { Dispatcher.BeginInvoke(() => Send(new { type = "sync-auth-result", success = false, message = ex.Message })); }
    }

    private async Task SaveAdminUserAsync(JsonElement message)
    {
        try
        {
            var config = ConfigStore.Load(); if (!Bool(config, "sync_is_admin")) throw new InvalidOperationException("当前同步账号不是管理员。");
            var username = Text(message, "username").Trim().ToLowerInvariant(); var password = Text(message, "password");
            var payload = new { username, password, is_admin = message.TryGetProperty("is_admin", out var admin) && admin.ValueKind == JsonValueKind.True };
            var id = Number(message, "user_id", 0); var method = id > 0 ? "PUT" : "POST";
            var path = Text(config, "sync_url").TrimEnd('/') + "/v1/admin/users" + (id > 0 ? "/" + id : "");
            await SyncRequestAsync(path, method, Text(config, "sync_token"), payload).ConfigureAwait(false);
            Dispatcher.BeginInvoke(() => Send(new { type = "admin-result", success = true, message = "同步账号已保存。" }));
        }
        catch (Exception ex) { Dispatcher.BeginInvoke(() => Send(new { type = "admin-result", success = false, message = ex.Message })); }
    }

    private async Task DeleteAdminUserAsync(int userId)
    {
        try
        {
            var config = ConfigStore.Load(); if (!Bool(config, "sync_is_admin")) throw new InvalidOperationException("当前同步账号不是管理员。");
            await SyncRequestAsync(Text(config, "sync_url").TrimEnd('/') + "/v1/admin/users/" + userId, "DELETE", Text(config, "sync_token"), null).ConfigureAwait(false);
            Dispatcher.BeginInvoke(() => Send(new { type = "admin-result", success = true, message = "同步账号已删除。" }));
        }
        catch (Exception ex) { Dispatcher.BeginInvoke(() => Send(new { type = "admin-result", success = false, message = ex.Message })); }
    }

    private async Task UploadImageAsync(JsonElement message)
    {
        var id = Text(message, "id");
        try
        {
            if (!_sessions.TryGetValue(id, out var session) || !_sessionHosts.TryGetValue(id, out var host)) throw new InvalidOperationException("终端会话已关闭。");
            var encoded = Text(message, "data");
            if (encoded.Length == 0 || encoded.Length > 28_000_000) throw new InvalidDataException("图片为空或超过 20 MB。");
            var bytes = Convert.FromBase64String(encoded);
            if (bytes.Length > 20 * 1024 * 1024) throw new InvalidDataException("图片超过 20 MB。");
            var prompt = Text(message, "prompt");
            var path = await UploadImageBytesAsync(host, bytes, "jpg").ConfigureAwait(false);
            session.Write(WithAttachmentPrompt(prompt, "请查看这张图片：" + path) + "\r");
            Dispatcher.BeginInvoke(() => Send(new { type = "image-uploaded", id, path }));
        }
        catch (Exception ex) { Dispatcher.BeginInvoke(() => Send(new { type = "error", id, message = ex.Message })); }
    }

    private async Task UploadFileAsync(JsonElement message)
    {
        var id = Text(message, "id");
        try
        {
            if (!_sessions.TryGetValue(id, out var session) || !_sessionHosts.TryGetValue(id, out var host)) throw new InvalidOperationException("终端会话已关闭。");
            var rawFileName = Text(message, "file_name").Replace('\\', '/');
            var fileName = rawFileName.Split('/').LastOrDefault() ?? "";
            if (string.IsNullOrWhiteSpace(fileName) || fileName.Length > 255 || fileName.Any(char.IsControl)) throw new InvalidDataException("文件名为空或格式无效。");
            var encoded = Text(message, "data");
            if (encoded.Length == 0 || encoded.Length > 28_000_000) throw new InvalidDataException("文件为空或超过 20 MB。");
            var bytes = Convert.FromBase64String(encoded);
            if (bytes.Length == 0 || bytes.Length > 20 * 1024 * 1024) throw new InvalidDataException("文件为空或超过 20 MB。");
            var extension = Path.GetExtension(fileName).ToLowerInvariant();
            if (extension.Length < 2 || extension.Length > 16 || extension.Skip(1).Any(character => !((character >= 'a' && character <= 'z') || (character >= '0' && character <= '9')))) extension = "";
            var prompt = Text(message, "prompt");
            var path = await UploadFileBytesAsync(host, bytes, extension).ConfigureAwait(false);
            session.Write(WithAttachmentPrompt(prompt, "请查看文件 " + QuoteShell(fileName) + "，路径：" + QuoteShell(path)) + "\r");
            Dispatcher.BeginInvoke(() => Send(new { type = "file-uploaded", id, path, file_name = fileName }));
        }
        catch (Exception ex) { Dispatcher.BeginInvoke(() => Send(new { type = "error", id, message = ex.Message })); }
    }

    private static string WithAttachmentPrompt(string prompt, string instruction)
    {
        var normalized = string.Join(" ", prompt.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries));
        return normalized.Length == 0 ? instruction : normalized + " " + instruction;
    }

    private void ReadClipboardImage(JsonElement message)
    {
        var id = Text(message, "id");
        try
        {
            if (!_sessions.ContainsKey(id)) throw new InvalidOperationException("终端会话已关闭。");
            if (!Clipboard.ContainsImage()) throw new InvalidOperationException("剪贴板中没有图片，请先复制一张图片。");
            var image = Clipboard.GetImage() ?? throw new InvalidOperationException("无法读取剪贴板图片。");
            if ((long)image.PixelWidth * image.PixelHeight > 40_000_000) throw new InvalidDataException("图片尺寸过大（最多 4000 万像素）。");
            var encoder = new PngBitmapEncoder();
            encoder.Frames.Add(BitmapFrame.Create(image));
            using var stream = new MemoryStream();
            encoder.Save(stream);
            if (stream.Length > 20 * 1024 * 1024) throw new InvalidDataException("剪贴板图片超过 20 MB。");
            Send(new
            {
                type = "clipboard-image",
                id,
                success = true,
                data = Convert.ToBase64String(stream.ToArray()),
                width = image.PixelWidth,
                height = image.PixelHeight
            });
        }
        catch (Exception ex)
        {
            Send(new { type = "clipboard-image", id, success = false, message = ex.Message });
        }
    }

    private void WriteClipboardText(JsonElement message)
    {
        var requestId = Text(message, "request_id");
        try
        {
            var text = Text(message, "text");
            if (text.Length == 0) throw new InvalidDataException("没有可复制的选中文字。");
            Clipboard.SetText(text, TextDataFormat.UnicodeText);
            if (requestId.Length > 0) Send(new { type = "clipboard-write-result", request_id = requestId, success = true });
        }
        catch (Exception ex)
        {
            if (requestId.Length > 0) Send(new { type = "clipboard-write-result", request_id = requestId, success = false, message = ex.Message });
            else Send(new { type = "notice", message = ex.Message });
        }
    }

    private async Task<string> UploadImageBytesAsync(JsonObject host, byte[] bytes, string extension)
    {
        if (bytes.Length == 0 || bytes.Length > 20 * 1024 * 1024) throw new InvalidDataException("图片为空或超过 20 MB。");
        var pathName = Guid.NewGuid().ToString("N") + "." + extension;
        var remote = "umask 077; dir=\"$HOME/.remote-dev-terminal/images\"; mkdir -p -- \"$dir\" || exit 1; tmp=\"$dir/." + pathName + ".tmp\"; target=\"$dir/" + pathName + "\"; cat > \"$tmp\" && mv -- \"$tmp\" \"$target\" && printf '\\nRDT_IMAGE_PATH %s\\n' \"$target\"";
        var (exitCode, output, error) = await RunSshCommandAsync(host, remote, bytes, 60_000).ConfigureAwait(false);
        if (exitCode != 0) throw new InvalidOperationException(error.Trim().Length > 0 ? error.Trim() : "远程图片上传失败。");
        var pathLine = output.Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries).LastOrDefault(line => line.StartsWith("RDT_IMAGE_PATH ", StringComparison.Ordinal));
        var path = pathLine?.Substring("RDT_IMAGE_PATH ".Length).Trim() ?? "";
        if (!path.StartsWith("/", StringComparison.Ordinal)) throw new InvalidDataException("远端没有返回有效图片路径。");
        return path;
    }

    private async Task<string> UploadFileBytesAsync(JsonObject host, byte[] bytes, string extension)
    {
        if (bytes.Length == 0 || bytes.Length > 20 * 1024 * 1024) throw new InvalidDataException("文件为空或超过 20 MB。");
        var pathName = Guid.NewGuid().ToString("N") + extension;
        var remote = "umask 077; dir=\"$HOME/.remote-dev-terminal/files\"; mkdir -p -- \"$dir\" || exit 1; tmp=\"$dir/." + pathName + ".tmp\"; target=\"$dir/" + pathName + "\"; cat > \"$tmp\" && mv -- \"$tmp\" \"$target\" && printf '\\nRDT_FILE_PATH %s\\n' \"$target\"";
        var (exitCode, output, error) = await RunSshCommandAsync(host, remote, bytes, 60_000).ConfigureAwait(false);
        if (exitCode != 0) throw new InvalidOperationException(error.Trim().Length > 0 ? error.Trim() : "远程文件上传失败。");
        var pathLine = output.Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries).LastOrDefault(line => line.StartsWith("RDT_FILE_PATH ", StringComparison.Ordinal));
        var path = pathLine?.Substring("RDT_FILE_PATH ".Length).Trim() ?? "";
        if (!path.StartsWith("/", StringComparison.Ordinal)) throw new InvalidDataException("远端没有返回有效文件路径。");
        return path;
    }

    private async Task UploadImagePathAsync(JsonElement message)
    {
        var requestId = Text(message, "request_id"); var sessionId = Text(message, "id");
        try
        {
            if (!_sessions.TryGetValue(sessionId, out var session) || !_sessionHosts.TryGetValue(sessionId, out var host)) throw new InvalidOperationException("终端会话已关闭。");
            var sourcePath = Path.GetFullPath(Text(message, "image_path"));
            if (!File.Exists(sourcePath)) throw new FileNotFoundException("本地图片不存在。", sourcePath);
            using var image = Image.FromFile(sourcePath);
            using var buffer = new MemoryStream();
            image.Save(buffer, ImageFormat.Png);
            if (buffer.Length > 20 * 1024 * 1024) throw new InvalidDataException("图片转换为 PNG 后超过 20 MB。");
            var prefix = Text(message, "prompt_prefix"); if (prefix.Length == 0) prefix = "请查看这张图片：";
            var path = await UploadImageBytesAsync(host, buffer.ToArray(), "png").ConfigureAwait(false);
            session.Write(prefix + " " + QuoteShell(path) + "\r");
            Dispatcher.BeginInvoke(() => Send(new { type = "mcp-image-result", request_id = requestId, result = new { path } }));
        }
        catch (Exception ex) { Dispatcher.BeginInvoke(() => Send(new { type = "mcp-image-result", request_id = requestId, error = ex.Message })); }
    }

    private async Task GetSshPublicKeyAsync(JsonElement message)
    {
        var requestId = Text(message, "request_id");
        try
        {
            var sshDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".ssh");
            var keyPath = Path.Combine(sshDir, "id_ed25519"); var publicPath = keyPath + ".pub";
            if (!File.Exists(publicPath) && message.TryGetProperty("generate_if_missing", out var generate) && generate.ValueKind == JsonValueKind.True)
            {
                Directory.CreateDirectory(sshDir);
                var keygen = Path.Combine(Path.GetDirectoryName(SshExecutable())!, "ssh-keygen.exe");
                var start = new ProcessStartInfo(keygen) { Arguments = "-t ed25519 -N \"\" -f " + QuoteArgument(keyPath), UseShellExecute = false, CreateNoWindow = true, RedirectStandardOutput = true, RedirectStandardError = true };
                using var process = Process.Start(start) ?? throw new InvalidOperationException("无法启动 ssh-keygen。");
                await Task.Run(() => process.WaitForExit()).ConfigureAwait(false);
                if (process.ExitCode != 0) throw new InvalidOperationException(process.StandardError.ReadToEnd());
            }
            if (!File.Exists(publicPath)) throw new FileNotFoundException("未找到 ~/.ssh/id_ed25519.pub；可用 generate_if_missing=true 自动生成。");
            var result = new { path = publicPath, public_key = File.ReadAllText(publicPath, Encoding.UTF8).Trim() };
            Dispatcher.BeginInvoke(() => Send(new { type = "mcp-public-key", request_id = requestId, result }));
        }
        catch (Exception ex) { Dispatcher.BeginInvoke(() => Send(new { type = "mcp-public-key", request_id = requestId, error = ex.Message })); }
    }

    private async Task BrowseDirectoriesAsync(JsonElement message)
    {
        var requestId = Text(message, "request_id");
        var requested = Text(message, "path");
        if (requested.Length == 0) requested = "~";
        object reply;
        try
        {
            var host = JsonNode.Parse(message.GetProperty("host").GetRawText()) as JsonObject ?? throw new InvalidDataException("主机配置无效。");
            const string listingScript = """
                dir=$1
                case "$dir" in
                    '~') dir=$HOME ;;
                    '~/'*) dir="$HOME/${dir#??}" ;;
                    -*) dir="./$dir" ;;
                esac
                unset CDPATH
                if ! cd "$dir" 2>/dev/null || [ ! -r . ] || [ ! -x . ]; then
                    printf '%s\n' '目录不存在或没有读取权限。' >&2
                    exit 2
                fi
                printf '\000RDT_DIRECTORY_LIST\000%s\000' "$PWD"
                for entry in ./* ./.[!.]* ./..?*; do
                    if [ -d "$entry" ]; then
                        printf '%s\000' "${entry#./}"
                    fi
                done
                """;
            var remote = "sh -c " + QuoteShell(listingScript.Replace("\r\n", "\n")) + " rdt-browse " + QuoteShell(requested);
            var result = await Task.Run(() => RunSshCommandAsync(host, remote, null, 25_000)).ConfigureAwait(false);
            if (result.ExitCode != 0)
            {
                var error = result.Error.Trim();
                if (error.IndexOf("Host key verification failed", StringComparison.OrdinalIgnoreCase) >= 0)
                    error = "SSH 主机指纹未确认或已变更。请先核对主机指纹，再浏览远端目录。";
                throw new InvalidOperationException(error.Length > 0 ? error : "读取远端目录失败。");
            }

            const string marker = "\0RDT_DIRECTORY_LIST\0";
            var start = result.Output.IndexOf(marker, StringComparison.Ordinal);
            if (start < 0 || !result.Output.EndsWith("\0", StringComparison.Ordinal))
                throw new InvalidDataException("远端未返回有效的目录列表。");
            var fields = result.Output.Substring(start + marker.Length).Split('\0');
            var current = fields[0];
            if (!current.StartsWith("/", StringComparison.Ordinal))
                throw new InvalidDataException("远端未返回有效的绝对路径。");
            var prefix = current.TrimEnd('/') + "/";
            var entries = fields.Skip(1)
                .Where(name => name.Length > 0 && name.IndexOf('/') < 0 && name != "." && name != "..")
                .OrderBy(name => name, StringComparer.OrdinalIgnoreCase)
                .Select(name => new { name, path = prefix + name }).ToArray();
            reply = new { type = "browse-result", request_id = requestId, current, directories = entries };
        }
        catch (Exception ex)
        {
            reply = new { type = "browse-result", request_id = requestId, error = ex.Message, current = requested, directories = new JsonArray() };
        }
        await Dispatcher.InvokeAsync(() => Send(reply)).Task.ConfigureAwait(false);
    }

    private async Task BrowseRemoteFilesAsync(JsonElement message, bool search)
    {
        var requestId=Text(message,"request_id"); var path=Text(message,"path"); if(path.Length==0)path="~";
        object reply;
        try
        {
            var host=JsonNode.Parse(message.GetProperty("host").GetRawText()) as JsonObject ?? throw new InvalidDataException("主机配置无效。");
            var query=Text(message,"query");
            if(Bool(host,"is_local"))
            {
                var localPath=path=="~"?Environment.GetFolderPath(Environment.SpecialFolder.UserProfile):path;
                if(search)
                {
                    var localFiles=Directory.EnumerateFiles(localPath,"*",SearchOption.AllDirectories).Where(file=>Path.GetFileName(file).Contains(query,StringComparison.OrdinalIgnoreCase)).Take(1000).Select(file=>new {name=Path.GetFileName(file),path=file,size=new FileInfo(file).Length}).ToArray();
                    reply=new {type="remote-files-result",request_id=requestId,current=localPath,files=localFiles};
                }
                else
                {
                    var dirs=Directory.EnumerateDirectories(localPath).Select(dir=>new{name=Path.GetFileName(dir),path=dir}).ToArray();
                    var files=Directory.EnumerateFiles(localPath).Select(file=>new{name=Path.GetFileName(file),path=file,size=new FileInfo(file).Length}).ToArray();
                    reply=new {type="remote-files-result",request_id=requestId,current=localPath,directories=dirs,files};
                }
                await Dispatcher.InvokeAsync(()=>Send(reply)).Task.ConfigureAwait(false);return;
            }
            string script;
            if(search)
            {
                var root=path=="~"?"\"$HOME\"":QuoteShell(path);
                script=$"cd -- {root} && find \"$PWD\" -type f -iname {QuoteShell("*"+query+"*")} -printf '%p\\0%s\\0' 2>/dev/null | head -z -n 1000";
            }
            else
            {
                var root=path=="~"?"\"$HOME\"":QuoteShell(path);
                script=$"cd -- {root} && printf '\\0RDT_FILES\\0%s\\0' \"$PWD\" && find . -mindepth 1 -maxdepth 1 -type d -printf 'D\\0%f\\0' && find . -mindepth 1 -maxdepth 1 -type f -printf 'F\\0%f\\0%s\\0'";
            }
            var result=await Task.Run(()=>RunSshCommandAsync(host,script,null,90_000)).ConfigureAwait(false);
            if(result.ExitCode!=0)throw new InvalidOperationException(result.Error.Trim().Length>0?result.Error.Trim():"读取远端目录失败。");
            if(search)
            {
                var fields=result.Output.Split('\0'); var files=new List<object>();
                for(int i=0;i+1<fields.Length;i+=2) if(fields[i].StartsWith("/", StringComparison.Ordinal)) files.Add(new {name=Path.GetFileName(fields[i]),path=fields[i],size=long.TryParse(fields[i+1],out var n)?n:0});
                reply=new {type="remote-files-result",request_id=requestId,current=path,files};
            }
            else
            {
                var fields=result.Output.Split('\0'); var marker=Array.IndexOf(fields,"RDT_FILES"); if(marker<0)throw new InvalidDataException("远端未返回有效目录列表。");
                var current=fields[marker+1]; var dirs=new List<object>();var files=new List<object>();var prefix=current.TrimEnd('/')+"/";
                for(int i=marker+2;i<fields.Length;)
                {
                    var kind=fields[i++]; if(kind=="D"&&i<fields.Length){var name=fields[i++];if(name.Length>0)dirs.Add(new{name,path=prefix+name});}
                    else if(kind=="F"&&i+1<fields.Length){var name=fields[i++];var size=long.TryParse(fields[i++],out var n)?n:0;if(name.Length>0)files.Add(new{name,path=prefix+name,size});} else break;
                }
                reply=new {type="remote-files-result",request_id=requestId,current,directories=dirs,files};
            }
        }
        catch(Exception ex){reply=new {type="remote-files-result",request_id=requestId,error=ex.Message};}
        await Dispatcher.InvokeAsync(()=>Send(reply)).Task.ConfigureAwait(false);
    }

    private async Task DownloadRemoteFileAsync(JsonElement message)
    {
        var requestId=Text(message,"request_id"); object reply;
        try
        {
            var host=JsonNode.Parse(message.GetProperty("host").GetRawText()) as JsonObject ?? throw new InvalidDataException("主机配置无效。");
            var path=Text(message,"path");if(!path.StartsWith("/", StringComparison.Ordinal)&&!Bool(host,"is_local"))throw new InvalidDataException("远端文件路径无效。");
            byte[] bytes;
            if(Bool(host,"is_local")) bytes=await ReadFileBytesAsync(path).ConfigureAwait(false);
            else
            {
                var quoted=QuoteShell(path);var result=await Task.Run(()=>RunSshCommandAsync(host,$"test -f {quoted} && test -r {quoted} && size=$(wc -c < {quoted}) && [ \"$size\" -le 20971520 ] && base64 < {quoted}",null,90_000)).ConfigureAwait(false);
                if(result.ExitCode!=0)throw new InvalidOperationException(result.Error.Trim().Length>0?result.Error.Trim():"文件读取失败或超过 20 MB。");
                bytes=Convert.FromBase64String(result.Output);
            }
            if(bytes.Length==0||bytes.Length>20*1024*1024)throw new InvalidDataException("文件为空或超过 20 MB。");
            var dialog=new Microsoft.Win32.SaveFileDialog{FileName=Path.GetFileName(path),Title="保存远端文件"};
            var chosen=await Dispatcher.InvokeAsync(()=>dialog.ShowDialog(this)==true).Task.ConfigureAwait(false);
            if(!chosen){reply=new {type="remote-file-download-result",request_id=requestId,error="已取消保存。"};}
            else{await WriteFileBytesAsync(dialog.FileName,bytes).ConfigureAwait(false);reply=new {type="remote-file-download-result",request_id=requestId,file_name=Path.GetFileName(path),size=bytes.Length};}
        }
        catch(Exception ex){reply=new {type="remote-file-download-result",request_id=requestId,error=ex.Message};}
        await Dispatcher.InvokeAsync(()=>Send(reply)).Task.ConfigureAwait(false);
    }

    private static async Task<byte[]> ReadFileBytesAsync(string path)
    {
        using var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read, 81920, true);
        using var buffer = new MemoryStream();
        await file.CopyToAsync(buffer).ConfigureAwait(false);
        return buffer.ToArray();
    }

    private static async Task WriteFileBytesAsync(string path, byte[] bytes)
    {
        using var file = new FileStream(path, FileMode.Create, FileAccess.Write, FileShare.None, 81920, true);
        await file.WriteAsync(bytes, 0, bytes.Length).ConfigureAwait(false);
    }

    private async Task<(int ExitCode, string Output, string Error)> RunSshCommandAsync(JsonObject host, string remote, byte[]? input, int timeoutMs)
    {
        var start = CreateSshStartInfo(host, remote);
        using var process = new Process { StartInfo = start };
        if (!process.Start()) throw new InvalidOperationException("无法启动 Windows OpenSSH。");
        var outputTask = process.StandardOutput.ReadToEndAsync(); var errorTask = process.StandardError.ReadToEndAsync();
        if (input is { Length: > 0 }) await process.StandardInput.BaseStream.WriteAsync(input, 0, input.Length).ConfigureAwait(false);
        process.StandardInput.Close();
        if (!await Task.Run(() => process.WaitForExit(timeoutMs)).ConfigureAwait(false))
        {
            try { process.Kill(); } catch { }
            throw new TimeoutException("SSH 操作超时。");
        }
        return (process.ExitCode, await outputTask.ConfigureAwait(false), await errorTask.ConfigureAwait(false));
    }

    private ProcessStartInfo CreateSshStartInfo(JsonObject host, string remote)
    {
        using var document = JsonDocument.Parse(host.ToJsonString());
        var (address, port) = ResolveSshEndpoint(document.RootElement);
        var username = Text(host, "username");
        var password = ReadHostPassword(Text(host, "credential_id"), username);
        var start = new ProcessStartInfo(SshExecutable())
        {
            Arguments = "-T -o " + (password.Length > 0 ? "BatchMode=no" : "BatchMode=yes") + " -o StrictHostKeyChecking=yes -o NumberOfPasswordPrompts=1 -o ConnectTimeout=8 -p " + port + " -l " + QuoteArgument(username) + " -- " + QuoteArgument(address) + " " + QuoteArgument(remote),
            UseShellExecute = false, CreateNoWindow = true, RedirectStandardInput = true, RedirectStandardOutput = true, RedirectStandardError = true,
            StandardOutputEncoding = Encoding.UTF8, StandardErrorEncoding = Encoding.UTF8
        };
        if (password.Length > 0)
        {
            start.EnvironmentVariables["SSH_ASKPASS"] = Process.GetCurrentProcess().MainModule?.FileName ?? SshExecutable();
            start.EnvironmentVariables["SSH_ASKPASS_REQUIRE"] = "force";
            start.EnvironmentVariables["DISPLAY"] = "rdt";
            start.EnvironmentVariables["RDT_ASKPASS_PASSWORD"] = password;
        }
        return start;
    }

    private void ShowMcpInfo()
    {
        if (!Dispatcher.CheckAccess())
        {
            Dispatcher.BeginInvoke(new Action(ShowMcpInfo));
            return;
        }
        var config = ConfigStore.Load();
        if (_mcpServer is null && Bool(config, "mcp_enabled")) StartMcpServer();
        var message = _mcpServer is null
            ? "MCP 服务当前未启动。请在系统设置中启用 MCP，然后重启 Remote Dev Terminal。"
            : $"MCP HTTP 服务：\nhttp://127.0.0.1:{_mcpServer.Port}/mcp\n\n发现文件：\n{Path.Combine(Path.GetTempPath(), "remote-dev-terminal-mcp.json")}\n\nstdio 接入：RemoteDevTerminal.exe --mcp-stdio";
        MessageBox.Show(this, message, "MCP 接入说明", MessageBoxButton.OK, MessageBoxImage.Information);
    }

    private void StartMcpServer()
    {
        try
        {
            if (!Bool(ConfigStore.Load(), "mcp_enabled")) return;
            var server = new McpServer(this);
            try
            {
                server.Start();
                _mcpServer = server;
            }
            catch
            {
                server.Dispose();
                throw;
            }
        }
        catch (Exception ex) { Send(new { type = "notice", message = "MCP 服务启动失败：" + ex.Message }); }
    }

    internal Task<JsonElement> InvokeMcpToolAsync(string name, JsonElement arguments)
    {
        var id = Guid.NewGuid().ToString("N");
        var completion = new TaskCompletionSource<JsonElement>(TaskCreationOptions.RunContinuationsAsynchronously);
        if (!_mcpCalls.TryAdd(id, completion)) throw new InvalidOperationException("无法创建 MCP 请求。");
        Dispatcher.BeginInvoke(() => Send(new { type = "mcp-tool", id, name, arguments = arguments.Clone() }));
        _ = Task.Delay(TimeSpan.FromSeconds(90)).ContinueWith(_ =>
        {
            if (_mcpCalls.TryRemove(id, out var pending)) pending.TrySetException(new TimeoutException("MCP 工具执行超时。"));
        });
        return completion.Task;
    }

    private void ResolveMcpCall(JsonElement message)
    {
        var id = Text(message, "id");
        if (!_mcpCalls.TryRemove(id, out var completion)) return;
        if (message.TryGetProperty("error", out var error) && error.ValueKind != JsonValueKind.Null)
            completion.TrySetException(new InvalidOperationException(error.GetString() ?? error.ToString()));
        else if (message.TryGetProperty("result", out var result)) completion.TrySetResult(result.Clone());
        else completion.TrySetResult(JsonDocument.Parse("null").RootElement.Clone());
    }

    private static string SshExecutable() => SshTerminalSession.ResolveSshExecutable();
    private (string Address, int Port) ResolveSshEndpoint(JsonElement host, bool forceReprobe = false)
    {
        var candidates = SshCandidates(host);
        if (candidates.Count == 0) throw new ArgumentException("请输入有效的主机 SSH 地址和端口。");
        var ((lan, lanPort), (external, externalPort)) = ConfiguredSshEndpoints(host);
        var key = string.Join("\u001f", Text(host, "id"), Text(host, "username"), lan, lanPort.ToString(CultureInfo.InvariantCulture),
            external, externalPort.ToString(CultureInfo.InvariantCulture));
        if (candidates.Count == 1)
        {
            AnnounceSshEndpoint(host, key, candidates[0]);
            return candidates[0];
        }

        if (forceReprobe) _sshEndpointCache.TryRemove(key, out _);
        Lazy<(string Address, int Port, DateTime ExpiresAt)> NewProbe() =>
            new(() => ProbeSshEndpoint(candidates), LazyThreadSafetyMode.ExecutionAndPublication);
        var probe = _sshEndpointCache.GetOrAdd(key, _ => NewProbe());
        var resolution = probe.Value;
        if (resolution.ExpiresAt <= DateTime.UtcNow)
        {
            var refreshed = NewProbe();
            if (!_sshEndpointCache.TryUpdate(key, refreshed, probe))
                refreshed = _sshEndpointCache.GetOrAdd(key, _ => refreshed);
            resolution = refreshed.Value;
        }
        var endpoint = (resolution.Address, resolution.Port);
        AnnounceSshEndpoint(host, key, endpoint);
        return endpoint;
    }

    private static List<(string Address, int Port)> SshCandidates(JsonElement host)
    {
        var (lan, external) = ConfiguredSshEndpoints(host);
        var candidates = new List<(string Address, int Port)>();
        if (lan.Address.Length > 0 && lan.Port > 0 && !lan.Address.StartsWith("-", StringComparison.Ordinal))
            candidates.Add(lan);
        if (external.Address.Length > 0 && external.Port > 0 && !external.Address.StartsWith("-", StringComparison.Ordinal)
            && !candidates.Contains(external))
            candidates.Add(external);
        return candidates;
    }

    private static ((string Address, int Port) Lan, (string Address, int Port) External) ConfiguredSshEndpoints(JsonElement host)
    {
        var sharedPort = ParsePort(Text(host, "port"), 0);
        int RoutePort(string key)
        {
            var value = Text(host, key);
            return value.Length == 0 || (value == "0" && host.GetProperty(key).ValueKind == JsonValueKind.Number)
                ? sharedPort : ParsePort(value, 0);
        }

        var lan = SplitSshAddress(Text(host, "lan_address"), RoutePort("lan_port"));
        var oldAddress = Text(host, "address");
        var externalAddress = host.TryGetProperty("external_address", out var value) && value.ValueKind != JsonValueKind.Null
            ? Text(host, "external_address") : oldAddress;
        var external = SplitSshAddress(externalAddress, RoutePort("external_port"));
        if (lan.Address.Length == 0 && external.Address.Length == 0)
            external = SplitSshAddress(oldAddress, sharedPort);
        return (lan, external);
    }

    private static (string Address, int Port) SplitSshAddress(string value, int port)
    {
        var address = value.Trim();
        var inline = Regex.Match(address, @"^(?:\[([^\]]+)\](?::(\d+))?|([^:\s/]+):(\d+))$");
        if (!inline.Success) return (address, port);
        var bracketed = inline.Groups[1].Success;
        var inlinePort = inline.Groups[bracketed ? 2 : 4].Value;
        return (inline.Groups[bracketed ? 1 : 3].Value, inlinePort.Length > 0 ? ParsePort(inlinePort, 0) : port);
    }

    private void AnnounceSshEndpoint(JsonElement host, string signature, (string Address, int Port) endpoint)
    {
        var hostId = Text(host, "id");
        if (hostId.Length == 0) return;
        var value = signature + "\u001f" + endpoint.Address + ":" + endpoint.Port.ToString(CultureInfo.InvariantCulture);
        while (true)
        {
            if (_announcedSshEndpoints.TryGetValue(hostId, out var previous))
            {
                if (previous == value) return;
                if (_announcedSshEndpoints.TryUpdate(hostId, value, previous)) break;
            }
            else if (_announcedSshEndpoints.TryAdd(hostId, value)) break;
        }
        Dispatcher.BeginInvoke(() =>
        {
            if (_announcedSshEndpoints.TryGetValue(hostId, out var current) && current == value)
                Send(new { type = "host-endpoint", host_id = hostId, signature, address = endpoint.Address, port = endpoint.Port });
        });
    }

    private static (string Address, int Port, DateTime ExpiresAt) ProbeSshEndpoint(List<(string Address, int Port)> candidates)
    {
        foreach (var candidate in candidates)
            if (CanConnect(candidate.Address, candidate.Port))
                return (candidate.Address, candidate.Port, DateTime.UtcNow.AddSeconds(30));
        var fallback = candidates[0];
        return (fallback.Address, fallback.Port, DateTime.UtcNow.AddSeconds(2));
    }

    private static int ParsePort(string value, int fallback) => int.TryParse(value, out var port) && port is >= 1 and <= 65535 ? port : fallback;
    private static bool CanConnect(string address, int port)
    {
        try
        {
            using var client = new TcpClient();
            return client.ConnectAsync(address, port).Wait(TimeSpan.FromMilliseconds(1200)) && client.Connected;
        }
        catch (AggregateException) { return false; }
        catch (ArgumentException) { return false; }
    }

    private static string QuoteShell(string value) => "'" + value.Replace("'", "'\"'\"'") + "'";
    private static string QuoteArgument(string value) => SshTerminalSession.QuoteArgument(value);

    private void Send(object message)
    {
        if (!_ready) return;
        try { Browser.CoreWebView2.PostWebMessageAsJson(JsonSerializer.Serialize(message)); }
        catch (InvalidOperationException) { }
    }

    private static string Text(JsonElement element, string name)
    {
        if (!element.TryGetProperty(name, out var value) || value.ValueKind is JsonValueKind.Null or JsonValueKind.Undefined) return "";
        return value.ValueKind == JsonValueKind.String ? value.GetString() ?? "" : value.ToString();
    }

    private static int Number(JsonElement element, string name, int fallback) =>
        element.TryGetProperty(name, out var value) && value.TryGetInt32(out var result) ? result : fallback;

    private static string Text(JsonObject element, string name) => element[name]?.ToString() ?? "";
    private static int Int(JsonNode? value, int fallback)
    {
        try { return value?.GetValue<int>() ?? fallback; }
        catch { return int.TryParse(value?.ToString(), out var result) ? result : fallback; }
    }
    private static bool Bool(JsonObject element, string name)
    {
        try { return element[name]?.GetValue<bool>() ?? false; }
        catch { return bool.TryParse(element[name]?.ToString(), out var value) && value; }
    }
    private static JsonObject GetObject(JsonObject parent, string key)
    {
        if (parent[key] is JsonObject existing) return existing;
        var created = new JsonObject(); parent[key] = created; return created;
    }
    private static HashSet<string> StringSet(JsonNode? node) => new((node as JsonArray ?? new JsonArray()).Select(value => value?.ToString() ?? "").Where(value => value.Length > 0), StringComparer.Ordinal);
    private static JsonArray JsonArrayFrom(IEnumerable<string> values)
    {
        var array = new JsonArray(); foreach (var value in values) array.Add(value); return array;
    }
    private static JsonObject Clone(JsonObject value) => JsonNode.Parse(value.ToJsonString()) as JsonObject ?? new JsonObject();
    private static JsonObject ParseObject(string json) => JsonNode.Parse(json) as JsonObject ?? new JsonObject();
    private static string Hash(string value)
    {
        using var sha = SHA256.Create(); return BitConverter.ToString(sha.ComputeHash(Encoding.UTF8.GetBytes(value))).Replace("-", "").ToLowerInvariant().Substring(0, 32);
    }

    private void OnPowerModeChanged(object? sender, PowerModeChangedEventArgs e)
    {
        if (e.Mode != PowerModes.Resume || _disposed) return;
        _sshEndpointCache.Clear();
        Dispatcher.BeginInvoke(() => { if (!_disposed) Send(new { type = "network-resume" }); });
    }

    private void OnNetworkAddressChanged(object? sender, EventArgs e)
    {
        if (_disposed) return;
        _sshEndpointCache.Clear();
        Dispatcher.BeginInvoke(() => { if (!_disposed) Send(new { type = "network-resume" }); });
    }

    private void Window_Closed(object? sender, EventArgs e)
    {
        _disposed = true;
        SystemEvents.PowerModeChanged -= OnPowerModeChanged;
        NetworkChange.NetworkAddressChanged -= OnNetworkAddressChanged;
        _syncTimer.Stop(); _metricsTimer.Stop(); _quotaTimer.Stop();
        _mcpServer?.Dispose(); _mcpServer = null;
        foreach (var session in _sessions.Values.ToArray()) session.Dispose();
        _sessions.Clear();
        _sessionHosts.Clear();
        Browser.Dispose();
    }
}

internal sealed class SyncHttpException : InvalidOperationException
{
    public int StatusCode { get; }
    public int? Revision { get; }
    public SyncHttpException(int statusCode, string message, Exception inner, int? revision) : base(message, inner) { StatusCode = statusCode; Revision = revision; }
}
