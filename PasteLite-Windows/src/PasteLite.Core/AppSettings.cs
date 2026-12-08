using System;
using System.Collections.Generic;
using System.Linq;

namespace PasteLite.Core;

/// <summary>应用设置。与 macOS 端 <c>AppSettings</c> 对应，多了 Windows 专有的几项。</summary>
public sealed class AppSettings
{
    public int HistoryLimit { get; set; } = 400;
    public int RetentionDays { get; set; } = 30;
    /// <summary>呼出面板的热键；Windows 默认 Ctrl+Shift+V，避免与系统 Win+V 冲突。</summary>
    public string PanelHotkey { get; set; } = "Ctrl+Shift+V";
    public string StackHotkey { get; set; } = "Ctrl+Shift+C";
    public bool LaunchAtLogin { get; set; }
    public bool PastePlainTextByDefault { get; set; }
    public bool AutoCollectStack { get; set; }
    public bool ShowActionCards { get; set; } = true;
    public bool PlayFeedbackSound { get; set; }
    /// <summary>界面字体缩放，0.9 – 1.3。</summary>
    public double UiScale { get; set; } = 1.0;
    public string Theme { get; set; } = "system";
    /// <summary>不回采的应用（进程名，逗号分隔）。</summary>
    /// <summary>默认不采集的进程名：密码管理器。剪贴板里最容易被误存的隐私就是它们复制出来的内容。</summary>
    public List<string> ExcludedApps { get; set; } = DefaultExcludedApps();

    private static List<string> DefaultExcludedApps() => new()
    {
        "1Password", "KeePass", "Bitwarden", "Dashlane", "LastPass",
        "Enpass", "RoboForm", "NordPass", "Keeper", "Proton Pass"
    };
    /// <summary>面板出现方式：cursor（跟随鼠标）/ primary（主屏）。</summary>
    public string PanelPlacement { get; set; } = "cursor";
    public string CategoryOrder { get; set; } = "";

    public AppSettings Clone() => new()
    {
        HistoryLimit = HistoryLimit,
        RetentionDays = RetentionDays,
        PanelHotkey = PanelHotkey,
        StackHotkey = StackHotkey,
        LaunchAtLogin = LaunchAtLogin,
        PastePlainTextByDefault = PastePlainTextByDefault,
        AutoCollectStack = AutoCollectStack,
        ShowActionCards = ShowActionCards,
        PlayFeedbackSound = PlayFeedbackSound,
        UiScale = UiScale,
        Theme = Theme,
        ExcludedApps = new List<string>(ExcludedApps),
        PanelPlacement = PanelPlacement,
        CategoryOrder = CategoryOrder
    };

    public bool IsAppExcluded(string? processNameOrPath)
    {
        if (string.IsNullOrEmpty(processNameOrPath)) return false;
        var needle = processNameOrPath.ToLowerInvariant();
        return ExcludedApps.Any(app =>
            !string.IsNullOrWhiteSpace(app) && needle.Contains(app.Trim().ToLowerInvariant()));
    }
}
