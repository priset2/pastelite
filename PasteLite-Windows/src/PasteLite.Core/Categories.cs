using System;
using System.Collections.Generic;

namespace PasteLite.Core;

/// <summary>卡片板块（对应 macOS 端的「分类」，用户可见名称改为板块）。</summary>
public sealed class ClipCategory
{
    public string Id { get; set; } = Guid.NewGuid().ToString();
    public string Name { get; set; } = "";
    public string ColorHex { get; set; } = "#32D74B";
    public DateTimeOffset CreatedAt { get; set; } = DateTimeOffset.Now;

    /// <summary>新建板块时轮换取的色板。</summary>
    public static readonly string[] Palette =
    {
        "#FF453A", "#FF9F0A", "#FFD60A", "#32D74B",
        "#0A84FF", "#BF5AF2", "#FF375F", "#64D2FF"
    };

    public static string ColorHexFor(int index) => Palette[Math.Abs(index) % Palette.Length];
}

/// <summary>一条自动化规则：按来源应用归档，或按目标应用改粘贴方式。</summary>
public sealed class AutomationRule
{
    public string Id { get; set; } = Guid.NewGuid().ToString();
    public string Kind { get; set; } = RuleKinds.AutoArchive;
    public bool Enabled { get; set; } = true;
    /// <summary>匹配的应用名，逗号分隔，不区分大小写。</summary>
    public string AppPattern { get; set; } = "";
    /// <summary>自动归档时写入的板块名。</summary>
    public string CategoryName { get; set; } = "";
    public string Note { get; set; } = "";

    public bool Matches(string? appName)
    {
        if (!Enabled || string.IsNullOrWhiteSpace(AppPattern) || string.IsNullOrWhiteSpace(appName)) return false;
        foreach (var pattern in AppPattern.Split(',', ';', '，', '；'))
        {
            var trimmed = pattern.Trim();
            if (trimmed.Length == 0) continue;
            if (appName.Contains(trimmed, StringComparison.OrdinalIgnoreCase)) return true;
        }
        return false;
    }
}

public static class RuleKinds
{
    public const string AutoArchive = "autoArchive";
    public const string PlainTextPaste = "plainTextPaste";
}

/// <summary>内置规则：豆包内容自动归入「豆包」，粘贴到终端自动纯文本。</summary>
public static class DefaultRules
{
    public static List<AutomationRule> Create() => new()
    {
        new AutomationRule
        {
            Id = "rule.doubao",
            Kind = RuleKinds.AutoArchive,
            AppPattern = "豆包, Doubao, ChatGPT, Copilot",
            CategoryName = "AI 对话",
            Note = "从 AI 助手复制的内容自动归档"
        },
        new AutomationRule
        {
            Id = "rule.terminal",
            Kind = RuleKinds.PlainTextPaste,
            AppPattern = "WindowsTerminal, cmd, powershell, pwsh, iTerm, Terminal",
            Note = "粘到终端时去掉网页格式，只留纯文本"
        }
    };
}
