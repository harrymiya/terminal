using System.Diagnostics;
using System.IO;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace RemoteDevTerminal;

internal static class JarvisModel
{
    private const string CredentialTarget = "RemoteDevTerminal:jarvis-model";
    private static readonly HttpClient Http = new(new HttpClientHandler { AllowAutoRedirect = false })
    {
        Timeout = TimeSpan.FromSeconds(90), MaxResponseContentBufferSize = 1024 * 1024
    };

    public static JsonObject Load(bool includeKey = false)
    {
        var saved = CredentialStore.Read(CredentialTarget)?.Secret;
        var settings = saved is null ? new JsonObject() : JsonNode.Parse(saved) as JsonObject ?? new JsonObject();
        settings["mode"] ??= "cli";
        settings["executable"] ??= "codex.exe";
        settings["arguments"] ??= "[\"-a\",\"never\",\"exec\",\"-c\",\"mcp_servers={}\",\"--disable\",\"shell_tool\",\"--disable\",\"apps\",\"--sandbox\",\"read-only\",\"--skip-git-repo-check\",\"-\"]";
        if (!includeKey) settings.Remove("key");
        return settings;
    }

    private static string NormalizeApiEndpoint(string raw)
    {
        if (!Uri.TryCreate(raw.Trim(), UriKind.Absolute, out var endpoint)
            || endpoint.Host.Length == 0 || endpoint.UserInfo.Length > 0 || endpoint.Fragment.Length > 0
            || (endpoint.Scheme != "https" && !(endpoint.Scheme == "http" && endpoint.IsLoopback)))
            throw new InvalidDataException("请填写 HTTPS Chat Completions 地址。本机 API 可使用 HTTP。");
        var builder = new UriBuilder(endpoint);
        var path = builder.Path.TrimEnd('/');
        if (!Regex.IsMatch(path, @"/chat/completions$", RegexOptions.IgnoreCase))
        {
            if (path.Length == 0)
                builder.Path = endpoint.Host.Equals("api.deepseek.com", StringComparison.OrdinalIgnoreCase)
                    ? "/chat/completions"
                    : "/v1/chat/completions";
            else
                builder.Path = path + "/chat/completions";
        }
        return builder.Uri.AbsoluteUri;
    }

    private static bool EndpointsEquivalent(string first, string second)
    {
        if (string.IsNullOrWhiteSpace(first) || string.IsNullOrWhiteSpace(second)) return false;
        try
        {
            var a = new Uri(NormalizeApiEndpoint(first));
            var b = new Uri(NormalizeApiEndpoint(second));
            if (string.Equals(a.AbsoluteUri, b.AbsoluteUri, StringComparison.Ordinal)) return true;
            if (a.Host.Equals("api.deepseek.com", StringComparison.OrdinalIgnoreCase)
                && string.Equals(a.Scheme, b.Scheme, StringComparison.OrdinalIgnoreCase)
                && a.Port == b.Port
                && string.Equals(a.Query, b.Query, StringComparison.Ordinal))
            {
                var ap = a.AbsolutePath.TrimEnd('/');
                var bp = b.AbsolutePath.TrimEnd('/');
                return (ap == "/chat/completions" || ap == "/v1/chat/completions")
                    && (bp == "/chat/completions" || bp == "/v1/chat/completions");
            }
        }
        catch { }
        return false;
    }

    public static void Save(JsonElement input)
    {
        var settings = new JsonObject();
        foreach (var field in new[] { "mode", "executable", "arguments", "endpoint", "model", "key" })
            settings[field] = input.TryGetProperty(field, out var value) && value.ValueKind == JsonValueKind.String
                ? value.GetString()?.Trim() ?? "" : "";
        Validate(settings);
        var previous = Load(includeKey: true);
        var prevEndpoint = Text(previous, "endpoint");
        if (Text(settings, "key").Length == 0 && EndpointsEquivalent(Text(settings, "endpoint"), prevEndpoint))
            settings["key"] = Text(previous, "key");
        CredentialStore.Write(CredentialTarget, Environment.UserName, settings.ToJsonString());
    }

    private static string Text(JsonObject settings, string field) => settings[field]?.GetValue<string>() ?? "";

    private static string[] Validate(JsonObject settings)
    {
        switch (Text(settings, "mode"))
        {
            case "cli":
                if (Text(settings, "executable").Length == 0)
                    throw new InvalidDataException("请配置本机 CLI 可执行文件。");
                try
                {
                    var args = JsonSerializer.Deserialize<string[]>(Text(settings, "arguments"));
                    if (args is not null && args.All(argument => argument is not null)) return args;
                }
                catch (JsonException) { }
                throw new InvalidDataException("CLI 参数应为 JSON 字符串数组。");
            case "api":
                NormalizeApiEndpoint(Text(settings, "endpoint"));
                if (Text(settings, "model").Length == 0) throw new InvalidDataException("请填写 API 模型名称。");
                return Array.Empty<string>();
            default:
                throw new InvalidDataException("请选择 CLI 或 API 驱动。");
        }
    }

    private static string ReadApiErrorDetail(string body)
    {
        try
        {
            using var doc = JsonDocument.Parse(body);
            if (doc.RootElement.TryGetProperty("error", out var err)
                && err.TryGetProperty("message", out var msg)
                && msg.ValueKind == JsonValueKind.String)
            {
                var text = Regex.Replace(msg.GetString() ?? "", @"\s+", " ").Trim();
                if (text.Length > 0) return "：" + (text.Length <= 160 ? text : text.Substring(0, 160));
            }
        }
        catch { }
        return "";
    }

    private static string BuildApiPayload(string resolvedEndpoint, string model, JsonElement messages, bool includeCompat)
    {
        var payload = new JsonObject
        {
            ["model"] = model,
            ["messages"] = JsonNode.Parse(messages.GetRawText()),
            ["stream"] = false,
        };
        if (includeCompat)
        {
            payload["response_format"] = new JsonObject { ["type"] = "json_object" };
            var host = Uri.TryCreate(resolvedEndpoint, UriKind.Absolute, out var uri) ? uri.Host : "";
            if (host.Equals("api.deepseek.com", StringComparison.OrdinalIgnoreCase))
                payload["thinking"] = new JsonObject { ["type"] = "disabled" };
            else if (host.Contains("siliconflow", StringComparison.OrdinalIgnoreCase))
                payload["enable_thinking"] = false;
        }
        return payload.ToJsonString();
    }

    private static bool ShouldRetryWithoutCompat(int statusCode, string detail)
    {
        if (statusCode is not (400 or 422)) return false;
        var lowered = detail.ToLowerInvariant();
        return lowered.Contains("response_format") || lowered.Contains("json_object")
            || lowered.Contains("thinking") || lowered.Contains("enable_thinking")
            || lowered.Contains("unsupported") || lowered.Contains("not support")
            || lowered.Contains("unrecognized") || lowered.Contains("unknown")
            || lowered.Contains("extra") || lowered.Contains("additional");
    }

    private static string ExtractApiContent(JsonElement root)
    {
        var message = root.GetProperty("choices")[0].GetProperty("message");
        if (message.TryGetProperty("content", out var content))
        {
            if (content.ValueKind == JsonValueKind.String)
            {
                var text = content.GetString();
                if (!string.IsNullOrWhiteSpace(text)) return text;
            }
            else if (content.ValueKind == JsonValueKind.Array)
            {
                var builder = new StringBuilder();
                foreach (var part in content.EnumerateArray())
                {
                    if (part.ValueKind == JsonValueKind.Object
                        && part.TryGetProperty("text", out var partText)
                        && partText.ValueKind == JsonValueKind.String)
                        builder.Append(partText.GetString());
                }
                if (builder.Length > 0) return builder.ToString();
            }
        }
        if (message.TryGetProperty("tool_calls", out var toolCalls)
            && toolCalls.ValueKind == JsonValueKind.Array && toolCalls.GetArrayLength() > 0)
        {
            return JsonSerializer.Serialize(new { tool_calls = toolCalls });
        }
        throw new InvalidDataException("模型 API 回复为空。");
    }

    public static async Task<string> CompleteAsync(string messagesJson)
    {
        var settings = Load(includeKey: true);
        var args = Validate(settings);
        if (messagesJson.Length > 512 * 1024) throw new InvalidDataException("Jarvis 请求内容过长。");
        if (Text(settings, "mode") == "cli") return await RunCliAsync(Text(settings, "executable"), args, messagesJson);

        var resolvedEndpoint = NormalizeApiEndpoint(Text(settings, "endpoint"));
        using var messages = JsonDocument.Parse(messagesJson);
        var key = Environment.GetEnvironmentVariable("RDT_JARVIS_API_KEY") ?? Text(settings, "key");
        foreach (var includeCompat in new[] { true, false })
        {
            using var request = new HttpRequestMessage(HttpMethod.Post, resolvedEndpoint);
            request.Content = new StringContent(
                BuildApiPayload(resolvedEndpoint, Text(settings, "model"), messages.RootElement, includeCompat),
                Encoding.UTF8,
                "application/json"
            );
            if (!string.IsNullOrWhiteSpace(key)) request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", key);
            try
            {
                using var response = await Http.SendAsync(request);
                var body = await response.Content.ReadAsStringAsync();
                if (!response.IsSuccessStatusCode)
                {
                    var detail = ReadApiErrorDetail(body);
                    if (includeCompat && ShouldRetryWithoutCompat((int)response.StatusCode, detail))
                        continue;
                    throw new InvalidDataException($"模型 API 返回 HTTP {(int)response.StatusCode}{detail}。");
                }
                using var result = JsonDocument.Parse(body);
                return ExtractApiContent(result.RootElement);
            }
            catch (Exception error) when (error is HttpRequestException or TaskCanceledException)
            {
                throw new InvalidDataException("模型 API 连接失败或响应超时。");
            }
            catch (Exception error) when (error is JsonException or KeyNotFoundException or IndexOutOfRangeException or InvalidOperationException)
            {
                throw new InvalidDataException("模型 API 响应格式无效。");
            }
        }
        throw new InvalidDataException("模型 API 请求失败。");
    }

    private static string[] EffectiveCliArguments(string executable, string[] arguments)
    {
        var list = arguments.ToList();
        var stem = Path.GetFileNameWithoutExtension(Environment.ExpandEnvironmentVariables(executable)).ToLowerInvariant();
        if (stem is "codex" or "codex2" or "codx")
        {
            var execIdx = list.IndexOf("exec");
            if (execIdx >= 0)
            {
                var extra = new List<string>();
                if (!list.Any(a => a.Contains("mcp_servers=", StringComparison.Ordinal)))
                {
                    extra.Add("-c");
                    extra.Add("mcp_servers={}");
                }
                foreach (var feature in new[] { "shell_tool", "apps" })
                {
                    if (!list.Contains(feature, StringComparer.Ordinal))
                    {
                        extra.Add("--disable");
                        extra.Add(feature);
                    }
                }
                if (extra.Count > 0) list.InsertRange(execIdx + 1, extra);
            }
        }
        return list.ToArray();
    }

    private static async Task<string> RunCliAsync(string executable, string[] arguments, string prompt)
    {
        var effectiveArgs = EffectiveCliArguments(executable, arguments);
        var work = Path.Combine(Path.GetTempPath(), "rdt-jarvis-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(work);
        try
        {
            using var process = new Process
            {
                StartInfo = new ProcessStartInfo
                {
                    FileName = Environment.ExpandEnvironmentVariables(executable),
                    Arguments = string.Join(" ", effectiveArgs.Select(SshTerminalSession.QuoteArgument)),
                    WorkingDirectory = work, UseShellExecute = false, CreateNoWindow = true,
                    RedirectStandardInput = true, RedirectStandardOutput = true, RedirectStandardError = true,
                    StandardOutputEncoding = Encoding.UTF8, StandardErrorEncoding = Encoding.UTF8
                }
            };
            try { process.Start(); }
            catch (System.ComponentModel.Win32Exception)
            {
                throw new InvalidDataException("无法启动本机 CLI，请检查可执行文件路径和参数。");
            }
            var output = process.StandardOutput.ReadToEndAsync();
            var drainError = process.StandardError.BaseStream.CopyToAsync(Stream.Null);
            var input = Task.Run(async () =>
            {
                using var stdin = process.StandardInput.BaseStream;
                var bytes = Encoding.UTF8.GetBytes(prompt);
                await stdin.WriteAsync(bytes, 0, bytes.Length);
            });
            var exited = Task.Run(() => process.WaitForExit());
            var complete = Task.WhenAll(input, output, drainError, exited);
            if (await Task.WhenAny(complete, Task.Delay(TimeSpan.FromSeconds(90))) != complete)
            {
                if (!process.HasExited) process.Kill();
                throw new InvalidDataException("CLI 响应超时。");
            }
            if (process.ExitCode != 0)
                throw new InvalidDataException($"CLI 退出码为 {process.ExitCode}，请检查本机登录状态和参数。");
            await complete;
            return output.Result;
        }
        finally
        {
            try { Directory.Delete(work, recursive: true); }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }
    }
}
