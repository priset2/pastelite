using System;
using System.IO;
using System.Threading;
using Avalonia.Threading;
using PasteLite.Core;
using PasteLite.Windows;
using PasteLite.Windows.Actions;

namespace PasteLite.App.Host;

/// <summary>
/// 应用壳：把 Core 的 HistoryService 和当前平台的剪贴板/托盘/热键接起来。
/// Windows 上用 Win32 实现；其它系统用 Avalonia 剪贴板的开发用实现，方便调试界面。
/// </summary>
public sealed class AppHost : IDisposable
{
    private readonly Win32Shell? _shell;
    private readonly JsonHistoryStorage _storage;
    private readonly Timer _saveTimer;
    private bool _savePending;
    private bool _disposed;

    private AppHost(HistoryService service, JsonHistoryStorage storage, Win32Shell? shell,
        IClipboardService clipboard)
    {
        Service = service;
        _storage = storage;
        _shell = shell;
        Clipboard = clipboard;
        Hotkeys = shell;
        Startup = shell is null ? null : new StartupAdapter();
        _saveTimer = new Timer(_ => Flush(), null, Timeout.Infinite, Timeout.Infinite);
    }

    public HistoryService Service { get; }
    public bool HasShell => _shell is not null;
    public string AttachmentDirectory { get; private set; } = "";
    public string? LastError { get; private set; }
    public IClipboardService Clipboard { get; private set; } = null!;
    public IHotkeyHost? Hotkeys { get; private set; }
    public IStartupRegistration? Startup { get; private set; }

    public static AppHost Create()
    {
        PasteLitePaths.Ensure();
        var storage = new JsonHistoryStorage();
        var attachments = new AttachmentStore(PasteLitePaths.Attachments);

        Win32Shell? shell = null;
        IClipboardService clipboard;
        IPaster paster;
        ISecretProtector secrets;

        if (OperatingSystem.IsWindows())
        {
            try
            {
                shell = new Win32Shell();
                shell.Start();
                clipboard = shell;
                paster = new WindowsPaster();
                secrets = new DpapiSecretProtector();
            }
            catch (Exception ex)
            {
                // 消息循环起不来时仍保证界面可用，只是不监听剪贴板
                LastErrorStatic = ex.Message;
                clipboard = new NoopClipboard();
                paster = new NoopPaster();
                secrets = new PlainSecretProtector();
            }
        }
        else
        {
            clipboard = new DevClipboard();
            paster = new NoopPaster();
            secrets = new PlainSecretProtector();
        }

        var service = new HistoryService(storage, clipboard, paster, secrets, attachments);
        var host = new AppHost(service, storage, shell, clipboard);
        host.AttachmentDirectory = attachments.DirectoryPath;
        service.Load();
        host.RegisterModules();

        if (shell is not null)
        {
            shell.Changed += (_, payload) => Dispatcher.UIThread.Post(() =>
            {
                service.Capture(payload);
                host.ScheduleSave();
            });
        }

        return host;
    }

    private static string? LastErrorStatic;

    private void RegisterModules()
    {
        Service.RegisterModule(new AudioModule());
        Service.RegisterModule(new AppearanceModule());
        Service.RegisterModule(new PowerModule());
        Service.RegisterModule(new StorageModule());
        Service.RegisterModule(new SystemSettingsModule());
        Service.RegisterModule(new SceneModule((id, value) => Service.RunActionById(id, value)));
    }

    public void ScheduleSave()
    {
        if (_disposed) return;
        _savePending = true;
        _saveTimer.Change(1200, Timeout.Infinite);
    }

    public void Flush()
    {
        if (!_savePending) return;
        _savePending = false;
        try { Service.Save(); } catch { /* 磁盘满或被占用时不阻塞界面 */ }
    }

    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        Flush();
        _saveTimer.Dispose();
        _shell?.Dispose();
    }
}

internal sealed class StartupAdapter : IStartupRegistration
{
    public bool IsEnabled => StartupRegistration.IsEnabled();
    public void SetEnabled(bool enabled) => StartupRegistration.SetEnabled(enabled);
}

internal sealed class WindowsPaster : IPaster
{
    public bool PasteIntoForeground() => Win32Paster.Paste();
}

/// <summary>开发/预览模式：没有剪贴板监听时不至于崩。</summary>
internal sealed class NoopClipboard : IClipboardService
{
    private ClipboardPayload _payload = new();
    public ClipboardPayload Read() => _payload;
    public void Write(ClipItem item, bool plainTextOnly = false) => _payload = new ClipboardPayload { Text = item.Text };
    public void WriteText(string text) => _payload = new ClipboardPayload { Text = text };
    public event EventHandler<ClipboardPayload>? Changed { add { } remove { } }
}

internal sealed class NoopPaster : IPaster
{
    public bool PasteIntoForeground() => false;
}

internal sealed class PlainSecretProtector : ISecretProtector
{
    public byte[] Protect(byte[] plain) => plain;
    public byte[]? Unprotect(byte[] cipher) => cipher;
}
