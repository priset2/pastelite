using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;
using Microsoft.Win32;
using PasteLite.Core;

namespace PasteLite.Windows.Actions;

internal static class RegistryTools
{
    internal static int? ReadInt(string path, string name)
    {
        if (!OperatingSystem.IsWindows()) return null;
        try
        {
            using var key = Registry.CurrentUser.OpenSubKey(path);
            if (key?.GetValue(name) is int value) return value;
            return null;
        }
        catch { return null; }
    }

    internal static bool WriteInt(string path, string name, int value)
    {
        if (!OperatingSystem.IsWindows()) return false;
        try
        {
            using var key = Registry.CurrentUser.CreateSubKey(path);
            key?.SetValue(name, value, RegistryValueKind.DWord);
            return true;
        }
        catch { return false; }
    }

    /// <summary>改完系统外观后广播，让资源管理器与已打开的窗口立刻换肤。</summary>
    internal static void BroadcastSettingChange()
    {
        if (!OperatingSystem.IsWindows()) return;
        Native.SendMessageTimeoutW(unchecked((IntPtr)0xFFFF), 0x001A, IntPtr.Zero, "ImmersiveColorSet",
            0x0002, 2000, out _);
    }
}

public sealed class AudioModule : IActionModule
{
    private static readonly ActionDefinition Volume = new("system.volume", "系统音量", "\uE767", "声音",
        new[] { "volume", "音量", "sound" }, ActionParameter.Number("音量", "%", 0, 100, 5, 40));
    private static readonly ActionDefinition Mute = new("system.mute", "静音", "\uE74F", "声音",
        new[] { "mute", "静音" }, ActionParameter.Toggle("静音"));

    public IEnumerable<ActionDefinition> Definitions => new[] { Volume, Mute };

    public ActionValue? ReadState(ActionDefinition definition)
    {
        if (definition.Id == "system.volume")
        {
            var volume = AudioEndpoint.GetVolume();
            return volume is null ? null : ActionValue.OfNumber(volume.Value);
        }
        var mute = AudioEndpoint.GetMute();
        return mute is null ? null : ActionValue.OfToggle(mute.Value);
    }

    public bool Execute(ActionDefinition definition, ActionValue value, IActionContext context) =>
        definition.Id switch
        {
            "system.volume" => AudioEndpoint.SetVolume(value.AsNumber ?? 40),
            "system.mute" => AudioEndpoint.SetMute(value.AsBool ?? true),
            _ => false
        };
}

public sealed class AppearanceModule : IActionModule
{
    private const string Personalize = @"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize";
    private static readonly ActionDefinition DarkMode = new("system.darkMode", "深色模式", "\uE793", "外观",
        new[] { "dark", "深色", "夜间" }, ActionParameter.Toggle("深色模式"));

    public IEnumerable<ActionDefinition> Definitions => new[] { DarkMode };

    public ActionValue? ReadState(ActionDefinition definition)
    {
        var apps = RegistryTools.ReadInt(Personalize, "AppsUseLightTheme");
        return apps is null ? null : ActionValue.OfToggle(apps == 0);
    }

    public bool Execute(ActionDefinition definition, ActionValue value, IActionContext context)
    {
        var dark = value.AsBool ?? true;
        var ok = RegistryTools.WriteInt(Personalize, "AppsUseLightTheme", dark ? 0 : 1) &
                 RegistryTools.WriteInt(Personalize, "SystemUsesLightTheme", dark ? 0 : 1);
        RegistryTools.BroadcastSettingChange();
        return ok;
    }
}

public sealed class PowerModule : IActionModule
{
    private static readonly ActionDefinition KeepAwake = new("system.keepAwake", "保持唤醒", "\uE7E8", "电源",
        new[] { "awake", "caffeine", "唤醒" }, ActionParameter.Toggle("屏幕常亮"));
    private static readonly ActionDefinition Lock = new("system.lock", "锁定屏幕", "\uE72E", "电源",
        new[] { "lock", "锁屏" }, null, isDestructive: true);
    private static readonly ActionDefinition Sleep = new("system.sleep", "睡眠", "\uE708", "电源",
        new[] { "sleep", "睡眠" }, null, isDestructive: true);

    public IEnumerable<ActionDefinition> Definitions => new[] { KeepAwake, Lock, Sleep };

    public ActionValue? ReadState(ActionDefinition definition)
    {
        if (definition.Id == "system.keepAwake") return ActionValue.OfToggle(_awake);
        return definition.Parameter?.DefaultValue;
    }

    private static bool _awake;

    public bool Execute(ActionDefinition definition, ActionValue value, IActionContext context)
    {
        switch (definition.Id)
        {
            case "system.keepAwake":
                var on = value.AsBool ?? true;
                Native.SetThreadExecutionState(on
                    ? Native.ES_CONTINUOUS | Native.ES_SYSTEM_REQUIRED | Native.ES_DISPLAY_REQUIRED
                    : Native.ES_CONTINUOUS);
                _awake = on;
                return true;
            case "system.lock":
                return Native.LockWorkStation();
            case "system.sleep":
                return Native.SetSuspendState(false, false, false);
            default:
                return false;
        }
    }
}

public sealed class StorageModule : IActionModule
{
    private static readonly ActionDefinition EmptyBin = new("system.emptyBin", "清空回收站", "\uE74D", "磁盘",
        new[] { "trash", "recycle", "回收站" }, null, isDestructive: true);
    private static readonly ActionDefinition OpenData = new("system.dataFolder", "打开数据目录", "\uE8B7", "磁盘",
        new[] { "data", "folder", "数据" });

    public IEnumerable<ActionDefinition> Definitions => new[] { EmptyBin, OpenData };

    public ActionValue? ReadState(ActionDefinition definition) => definition.Parameter?.DefaultValue;

    public bool Execute(ActionDefinition definition, ActionValue value, IActionContext context)
    {
        switch (definition.Id)
        {
            case "system.emptyBin":
                // 只保留进度条和音效，刻意不传 SHERB_NOCONFIRMATION：误点一次卡片就清空回收站是不可接受的
                Native.SHEmptyRecycleBinW(IntPtr.Zero, null, 0x00000002 | 0x00000004);
                return true;
            case "system.dataFolder":
                Process.Start(new ProcessStartInfo
                {
                    FileName = PasteLitePaths.Root,
                    UseShellExecute = true
                });
                context.Notify("已打开数据目录");
                return true;
            default:
                return false;
        }
    }
}

public sealed class SystemSettingsModule : IActionModule
{
    private static ActionDefinition Page(string id, string title, string keywords, string target) =>
        new(id, title, "\uE713", "系统设置", new[] { keywords }) { Hint = target };

    private static readonly List<(ActionDefinition Definition, string Uri)> Pages = new()
    {
        (Page("settings.sound", "声音设置", "audio 声音", "ms-settings:sound"), "ms-settings:sound"),
        (Page("settings.display", "显示设置", "display 屏幕", "ms-settings:display"), "ms-settings:display"),
        (Page("settings.bluetooth", "蓝牙与其他设备", "bluetooth 蓝牙", "ms-settings:bluetooth"), "ms-settings:bluetooth"),
        (Page("settings.network", "网络设置", "wifi 网络", "ms-settings:network"), "ms-settings:network"),
        (Page("settings.power", "电源与电池", "battery 电池", "ms-settings:batterysaver"), "ms-settings:batterysaver"),
        (Page("settings.apps", "已安装的应用", "apps 应用", "ms-settings:appsfeatures"), "ms-settings:appsfeatures")
    };

    public IEnumerable<ActionDefinition> Definitions => Pages.ConvertAll(p => p.Definition);

    public ActionValue? ReadState(ActionDefinition definition) => definition.Parameter?.DefaultValue;

    public bool Execute(ActionDefinition definition, ActionValue value, IActionContext context)
    {
        var page = Pages.Find(p => p.Definition.Id == definition.Id);
        if (string.IsNullOrEmpty(page.Uri)) return false;
        Process.Start(new ProcessStartInfo { FileName = page.Uri, UseShellExecute = true });
        return true;
    }
}

/// <summary>场景卡：一张卡按顺序执行多个已知动作。</summary>
public sealed class SceneModule : IActionModule
{
    private readonly Func<string, ActionValue, bool> _run;

    public SceneModule(Func<string, ActionValue, bool> run) => _run = run;

    private static readonly ActionDefinition Meeting = new("scene.meeting", "会议模式", "\uE7F0", "场景",
        new[] { "meeting", "会议" }, null, hint: "静音、音量 35、保持唤醒");
    private static readonly ActionDefinition Focus = new("scene.focus", "专注模式", "\uE81C", "场景",
        new[] { "focus", "专注" }, null, hint: "深色、音量 25、夜间");
    private static readonly ActionDefinition Present = new("scene.present", "演示模式", "\uE7F4", "场景",
        new[] { "present", "演示" }, null, hint: "静音、保持唤醒");

    public IEnumerable<ActionDefinition> Definitions => new[] { Meeting, Focus, Present };

    public ActionValue? ReadState(ActionDefinition definition) => definition.Parameter?.DefaultValue;

    public bool Execute(ActionDefinition definition, ActionValue value, IActionContext context)
    {
        return definition.Id switch
        {
            "scene.meeting" =>
                _run("system.mute", ActionValue.OfToggle(true)) &
                _run("system.volume", ActionValue.OfNumber(35)) &
                _run("system.keepAwake", ActionValue.OfToggle(true)),
            "scene.focus" =>
                _run("system.darkMode", ActionValue.OfToggle(true)) &
                _run("system.volume", ActionValue.OfNumber(25)),
            "scene.present" =>
                _run("system.mute", ActionValue.OfToggle(true)) &
                _run("system.keepAwake", ActionValue.OfToggle(true)),
            _ => false
        };
    }
}
