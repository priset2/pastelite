using System;
using System.Collections.Generic;
using System.IO;
using PasteLite.Core;

namespace PasteLite.Windows;

public static class PasteLitePaths
{
    public static string Root =>
        Environment.GetEnvironmentVariable("PASTELITE_DATA_DIR")
        ?? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "PasteLite");

    public static string Attachments => Path.Combine(Root, "Images");

    public static void Ensure()
    {
        Directory.CreateDirectory(Root);
        Directory.CreateDirectory(Attachments);
    }
}

/// <summary>JSON 落盘：原子写、坏文件改名保留，不丢用户数据。</summary>
public sealed class JsonHistoryStorage : IHistoryStorage
{
    private readonly string _root;

    public JsonHistoryStorage(string? root = null)
    {
        _root = root ?? PasteLitePaths.Root;
        Directory.CreateDirectory(_root);
        Directory.CreateDirectory(Path.Combine(_root, "Images"));
    }

    private string FilePath(string name) => Path.Combine(_root, name);

    private T? Read<T>(string name) where T : class
    {
        var path = FilePath(name);
        if (!File.Exists(path)) return null;
        try
        {
            return JsonCodec.Parse<T>(File.ReadAllText(path));
        }
        catch
        {
            TryQuarantine(path);
            return null;
        }
    }

    private static void TryQuarantine(string path)
    {
        try { File.Move(path, path + ".corrupt", overwrite: true); } catch { }
    }

    private void Write(string name, object value)
    {
        var path = FilePath(name);
        var temp = path + ".tmp";
        File.WriteAllText(temp, JsonCodec.Serialize(value));
        File.Move(temp, path, overwrite: true);
    }

    public List<ClipItem> LoadItems() => Read<HistoryFile>("history.json")?.Items ?? new List<ClipItem>();
    public void SaveItems(IReadOnlyList<ClipItem> items) =>
        Write("history.json", new HistoryFile { Items = new List<ClipItem>(items) });

    public List<ActionCard> LoadActions() => Read<ActionCardFile>("actions.json")?.Actions ?? new List<ActionCard>();
    public void SaveActions(IReadOnlyList<ActionCard> actions) =>
        Write("actions.json", new ActionCardFile { Actions = new List<ActionCard>(actions) });

    public List<ClipCategory> LoadCategories() =>
        Read<CategoryFile>("categories.json")?.Categories ?? new List<ClipCategory>();
    public void SaveCategories(IReadOnlyList<ClipCategory> categories) =>
        Write("categories.json", new CategoryFile { Categories = new List<ClipCategory>(categories) });

    public List<AutomationRule> LoadRules() => Read<RuleFile>("rules.json")?.Rules ?? new List<AutomationRule>();
    public void SaveRules(IReadOnlyList<AutomationRule> rules) =>
        Write("rules.json", new RuleFile { Rules = new List<AutomationRule>(rules) });

    public List<StackEntry> LoadStack() => Read<StackFile>("stack.json")?.Entries ?? new List<StackEntry>();
    public void SaveStack(IReadOnlyList<StackEntry> entries) =>
        Write("stack.json", new StackFile { Entries = new List<StackEntry>(entries) });

    public AppSettings LoadSettings() =>
        Read<AppSettings>("settings.json") ?? new AppSettings { LaunchAtLogin = StartupRegistration.IsEnabled() };

    public void SaveSettings(AppSettings settings) => Write("settings.json", settings);
}
