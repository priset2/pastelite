using System;
using System.Collections.Generic;
using System.IO;

namespace PasteLite.Core;

/// <summary>平台层要提供的剪贴板能力。</summary>
public interface IClipboardService
{
    /// <summary>读一次剪贴板；没有可用内容时返回空 payload。</summary>
    ClipboardPayload Read();

    /// <summary>把一张卡片写回剪贴板（尽量保留富文本 / 图片 / 文件等原始格式）。</summary>
    void Write(ClipItem item, bool plainTextOnly = false);

    void WriteText(string text);

    /// <summary>剪贴板内容变化。平台层自己去抖，避免一次复制触发多次。</summary>
    event EventHandler<ClipboardPayload>? Changed;
}

/// <summary>把当前剪贴板粘贴进前台应用。</summary>
public interface IPaster
{
    /// <summary>模拟一次 Ctrl+V。返回是否成功发出按键。</summary>
    bool PasteIntoForeground();
}

/// <summary>全局热键。文案形如 "Ctrl+Shift+V"、"Alt+Space"。</summary>
public interface IHotkeyHost
{
    bool TryRegister(string accelerator, Action callback, out string? error);
    void UnregisterAll();
}

/// <summary>系统托盘。菜单项文案由 App 决定。</summary>
public interface ITrayHost
{
    void Install(string tooltip, Action openPanel, Action openSettings, Action quit);
    void SetTooltip(string tooltip);
    void Remove();
}

/// <summary>机密内容保护（Windows 用 DPAPI，其它平台回退到明文标记）。</summary>
public interface ISecretProtector
{
    byte[] Protect(byte[] plain);
    byte[]? Unprotect(byte[] cipher);
}

public interface IStartupRegistration
{
    bool IsEnabled { get; }
    void SetEnabled(bool enabled);
}

/// <summary>动作执行上下文：动作模块拿它读写设置、弹提示。</summary>
public interface IActionContext
{
    AppSettings Settings { get; }
    void Notify(string message);
}

/// <summary>一个动作的执行器。</summary>
public interface IActionModule
{
    IEnumerable<ActionDefinition> Definitions { get; }
    /// <summary>读当前系统状态；不支持读取时返回参数默认值。</summary>
    ActionValue? ReadState(ActionDefinition definition);
    /// <summary>执行动作。返回值表示是否成功。</summary>
    bool Execute(ActionDefinition definition, ActionValue value, IActionContext context);
}

/// <summary>把顶层卡片按当前视图与搜索条件筛出来。</summary>
public enum PanelFilter { All, Text, Link, RichText, Color, Image, File, Pinned, Snippets, Actions }

/// <summary>附件（图片 / PDF）落盘；Core 直接做，因为只是文件操作。</summary>
public sealed class AttachmentStore
{
    private readonly string _directory;

    public AttachmentStore(string directory)
    {
        _directory = directory;
        Directory.CreateDirectory(_directory);
    }

    public string DirectoryPath => _directory;

    public string SavePng(byte[] png, Guid clipId)
    {
        var name = $"{clipId:N}.png";
        File.WriteAllBytes(Path.Combine(_directory, name), png);
        return name;
    }

    public string Save(byte[] data, Guid clipId, string extension)
    {
        var name = $"{clipId:N}.{extension.TrimStart('.')}";
        File.WriteAllBytes(Path.Combine(_directory, name), data);
        return name;
    }

    public string? PathOf(string? fileName)
    {
        if (string.IsNullOrEmpty(fileName)) return null;
        var path = Path.Combine(_directory, Safe(fileName));
        return File.Exists(path) ? path : null;
    }

    public void Delete(string? fileName)
    {
        if (string.IsNullOrEmpty(fileName)) return;
        try { File.Delete(Path.Combine(_directory, Safe(fileName))); } catch { /* 文件被占用时忽略 */ }
    }

    /// <summary>只取文件名本身。history.json 是纯文本、可被外部改写，不能让 "..\.." 之类跑出附件目录。</summary>
    private static string Safe(string fileName) => Path.GetFileName(fileName);

    /// <summary>清理没有被任何卡片引用的附件。</summary>
    public void PurgeOrphans(IEnumerable<string> referenced)
    {
        var keep = new HashSet<string>(referenced);
        foreach (var file in Directory.EnumerateFiles(_directory))
        {
            if (!keep.Contains(Path.GetFileName(file)))
            {
                try { File.Delete(file); } catch { /* 忽略 */ }
            }
        }
    }
}

/// <summary>持久化端口。Windows 用 JSON 文件，测试用内存实现。</summary>
public interface IHistoryStorage
{
    List<ClipItem> LoadItems();
    void SaveItems(IReadOnlyList<ClipItem> items);
    List<ActionCard> LoadActions();
    void SaveActions(IReadOnlyList<ActionCard> actions);
    List<ClipCategory> LoadCategories();
    void SaveCategories(IReadOnlyList<ClipCategory> categories);
    List<AutomationRule> LoadRules();
    void SaveRules(IReadOnlyList<AutomationRule> rules);
    List<StackEntry> LoadStack();
    void SaveStack(IReadOnlyList<StackEntry> entries);
    AppSettings LoadSettings();
    void SaveSettings(AppSettings settings);
}
