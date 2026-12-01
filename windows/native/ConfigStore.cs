using System.IO;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace RemoteDevTerminal;

internal static class ConfigStore
{
    private static readonly JsonSerializerOptions Options = new() { WriteIndented = true };
    private static readonly string RootPath = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.UserProfile),
        ".config", "remote-dev-terminal");
    private static string LegacyPath => Path.Combine(RootPath, "config.json");
    private static string SelectorPath => Path.Combine(RootPath, "active-profile");
    private static string LastAccountPath => Path.Combine(RootPath, "last-account-profile");

    private static string ActiveProfile()
    {
        try { return File.ReadAllText(SelectorPath).Trim(); }
        catch (IOException) { return ""; }
    }

    private static string ProfilePath(string profile) => profile == "offline"
        ? Path.Combine(RootPath, "profiles", "offline", "config.json")
        : Path.Combine(RootPath, "profiles", "accounts", profile.Substring("account:".Length), "config.json");

    private static string AccountProfile(string username)
    {
        using var sha = SHA256.Create();
        var hash = BitConverter.ToString(sha.ComputeHash(Encoding.UTF8.GetBytes(username.Trim().ToLowerInvariant())))
            .Replace("-", "").ToLowerInvariant();
        return "account:" + hash;
    }

    public static void ActivateOffline() => SetActiveProfile("offline");
    public static void ActivateAccount(string username)
    {
        var profile = AccountProfile(username);
        var destination = ProfilePath(profile);
        var active = ActiveProfile();
        var emptyAccount = AccountProfile("");
        var source = active == emptyAccount ? ProfilePath(active) : active.Length == 0 ? LegacyPath : "";
        if (source.Length > 0 && File.Exists(source) && !File.Exists(destination) && !string.Equals(source, destination, StringComparison.OrdinalIgnoreCase))
        {
            Directory.CreateDirectory(Path.GetDirectoryName(destination)!);
            File.Copy(source, destination);
        }
        Directory.CreateDirectory(RootPath);
        File.WriteAllText(LastAccountPath, profile);
        SetActiveProfile(profile);
    }
    public static void ActivateLastAccount()
    {
        var profile = "account:unclaimed";
        try { profile = File.ReadAllText(LastAccountPath).Trim(); }
        catch (IOException) { }
        if (!profile.StartsWith("account:", StringComparison.Ordinal)) profile = "account:unclaimed";
        SetActiveProfile(profile);
    }

    private static void SetActiveProfile(string profile)
    {
        Directory.CreateDirectory(RootPath);
        File.WriteAllText(SelectorPath + ".tmp", profile);
        if (File.Exists(SelectorPath)) File.Replace(SelectorPath + ".tmp", SelectorPath, null, true);
        else File.Move(SelectorPath + ".tmp", SelectorPath);
    }

    public static JsonObject Load()
    {
        JsonObject config;
        var profile = ActiveProfile();
        if (profile.Length == 0)
        {
            if (File.Exists(LegacyPath))
            {
                try { config = JsonNode.Parse(File.ReadAllText(LegacyPath)) as JsonObject ?? new JsonObject(); }
                catch (Exception ex) when (ex is IOException or JsonException)
                {
                    throw new InvalidDataException($"配置文件无法读取：{LegacyPath}\n{ex.Message}", ex);
                }
                profile = Bool(config, "offline_mode") ? "offline" : AccountProfile(Text(config, "sync_username"));
                if (profile == "account:") profile = "account:unclaimed";
                SetActiveProfile(profile);
                SaveAt(ProfilePath(profile), config);
            }
            else
            {
                profile = "account:unclaimed";
                SetActiveProfile(profile);
            }
        }
        var configPath = ProfilePath(profile);
        if (File.Exists(configPath))
        {
            try { config = JsonNode.Parse(File.ReadAllText(configPath)) as JsonObject ?? new JsonObject(); }
            catch (Exception ex) when (ex is IOException or JsonException)
            {
                throw new InvalidDataException($"配置文件无法读取：{configPath}\n{ex.Message}", ex);
            }
        }
        else config = new JsonObject();

        config["hosts"] ??= new JsonArray();
        config["agents"] ??= new JsonArray(
            new JsonObject { ["name"] = "Codex", ["command"] = "codex" },
            new JsonObject { ["name"] = "OpenCode", ["command"] = "opencode" },
            new JsonObject { ["name"] = "Antigravity", ["command"] = "agy" },
            new JsonObject { ["name"] = "Shell", ["command"] = "bash -l", ["icon"] = "brand:shell" });
        config["sync_url"] ??= "";
        config["sync_token"] ??= "";
        config["sync_username"] ??= "";
        config["offline_mode"] ??= false;
        config["auto_sync_enabled"] ??= true;
        config["sync_interval_seconds"] ??= 5;
        config["auto_enter"] ??= false;
        config["auto_enter_delay"] ??= 1000;
        config["agent_quota_interval_seconds"] ??= 60;
        config["host_metrics_interval_seconds"] ??= 5;
        config["theme"] ??= "cyberpunk";
        config["tiled"] ??= true;
        config["tile_layout"] ??= "grid";
        config["ui_scale"] ??= 100;
        config["mcp_enabled"] ??= true;
        return config;
    }

    public static void Save(JsonObject config)
    {
        var profile = ActiveProfile();
        if (profile.Length == 0) profile = Bool(config, "offline_mode") ? "offline" : AccountProfile(Text(config, "sync_username"));
        SaveAt(ProfilePath(profile), config);
    }

    private static void SaveAt(string configPath, JsonObject config)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(configPath)!);
        var temp = configPath + ".tmp-" + Guid.NewGuid().ToString("N");
        try
        {
            File.WriteAllText(temp, config.ToJsonString(Options));
            if (File.Exists(configPath)) File.Replace(temp, configPath, null, true);
            else File.Move(temp, configPath);
        }
        finally { if (File.Exists(temp)) File.Delete(temp); }
    }

    private static bool Bool(JsonObject value, string key) => value[key] is JsonValue node && node.TryGetValue<bool>(out var result) && result;
    private static string Text(JsonObject value, string key) => value[key] is JsonValue node && node.TryGetValue<string>(out var result) ? result ?? "" : "";
}
