using System;
using System.IO;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.ApplicationLifetimes;
using Avalonia.Input.Platform;
using Avalonia.Markup.Xaml;
using Avalonia.Platform;
using PasteLite.App.Host;
using PasteLite.App.Views;
using PasteLite.Core;

namespace PasteLite.App;

public partial class PasteLiteApplication : Application
{
    public static Func<IClipboard?>? ClipboardProvider;

    private AppHost? _host;
    private PanelWindow? _panel;
    private SettingsWindow? _settings;
    private StackWindow? _stack;
    private TrayIcon? _tray;
    private bool _quitting;

    public override void Initialize() => AvaloniaXamlLoader.Load(this);

    public override void OnFrameworkInitializationCompleted()
    {
        if (ApplicationLifetime is IClassicDesktopStyleApplicationLifetime desktop)
        {
            desktop.ShutdownMode = ShutdownMode.OnExplicitShutdown;
            desktop.ShutdownRequested += (_, _) =>
            {
                _host?.Flush();
            };

            _host = AppHost.Create();
            _panel = new PanelWindow(_host.Service, _host.AttachmentDirectory, OpenSettings, OpenStack);
            ClipboardProvider = () => _panel?.Clipboard;

            if (_host.Clipboard is DevClipboard dev)
            {
                dev.Start(payload =>
                {
                    _host.Service.Capture(payload);
                    _host.ScheduleSave();
                }, ClipboardProvider);
            }

            RegisterHotkeys();
            InstallTray(desktop);
            ShowPanel();
        }
        base.OnFrameworkInitializationCompleted();
    }

    private void RegisterHotkeys()
    {
        if (_host?.Hotkeys is not { } hotkeys) return;
        hotkeys.UnregisterAll();
        hotkeys.TryRegister(_host.Service.Settings.PanelHotkey, TogglePanel, out _);
        hotkeys.TryRegister(_host.Service.Settings.StackHotkey, OpenStack, out _);
    }

    private void InstallTray(IClassicDesktopStyleApplicationLifetime desktop)
    {
        if (_host?.HasShell == true) return;
        var menu = new NativeMenu();
        var open = new NativeMenuItem("打开面板");
        open.Click += (_, _) => ShowPanel();
        var settings = new NativeMenuItem("设置…");
        settings.Click += (_, _) => OpenSettings();
        var quit = new NativeMenuItem("退出");
        quit.Click += (_, _) => Quit(desktop);
        menu.Add(open);
        menu.Add(settings);
        menu.Add(new NativeMenuItemSeparator());
        menu.Add(quit);

        _tray = new TrayIcon
        {
            Icon = TrayIconFactory.Create(),
            ToolTipText = "PasteLite",
            Menu = menu,
            IsVisible = true
        };
        _tray.Clicked += (_, _) => ShowPanel();
    }

    private void ShowPanel()
    {
        _panel ??= new PanelWindow(_host!.Service, _host.AttachmentDirectory, OpenSettings, OpenStack);
        _panel.HideOnDeactivate = OperatingSystem.IsWindows();
        PasteLite.Windows.Win32Paster.Capture();
        _panel.ShowAtBottom();
    }

    private void TogglePanel()
    {
        if (_panel?.IsVisible == true) _panel.Hide();
        else ShowPanel();
    }

    private void OpenStack()
    {
        if (_host is null) return;
        if (_stack is { IsVisible: true })
        {
            _stack.Activate();
            return;
        }
        PasteLite.Windows.Win32Paster.Capture();
        _stack = new StackWindow(_host.Service, () => _host.ScheduleSave());
        _stack.Closed += (_, _) => _stack = null;
        _stack.Show();
    }

    private void OpenSettings()
    {
        if (_host is null) return;
        if (_settings is { IsVisible: true })
        {
            _settings.Activate();
            return;
        }
        _settings = new SettingsWindow(_host, () =>
        {
            RegisterHotkeys();
            _panel?.ReflectSettings();
        });
        _settings.Closed += (_, _) => _settings = null;
        _settings.Show();
    }

    private void Quit(IClassicDesktopStyleApplicationLifetime desktop)
    {
        if (_quitting) return;
        _quitting = true;
        _host?.Flush();
        desktop.Shutdown();
    }
}

internal static class TrayIconFactory
{
    /// <summary>程序内画一个 32×32 的圆角方块作为托盘图标，避免额外资源文件。</summary>
    public static WindowIcon Create()
    {
        const int size = 32;
        const int radius = 8;
        var pixels = new byte[size * size * 4];
        for (var y = 0; y < size; y++)
        {
            for (var x = 0; x < size; x++)
            {
                var i = (y * size + x) * 4;
                var cx = Math.Min(x, size - 1 - x);
                var cy = Math.Min(y, size - 1 - y);
                var inside = cx >= radius || cy >= radius ||
                             (radius - cx) * (radius - cx) + (radius - cy) * (radius - cy) <= radius * radius;
                if (!inside)
                {
                    pixels[i + 3] = 0;
                    continue;
                }
                var t = y / (double)(size - 1);
                pixels[i + 0] = (byte)(10 + 30 * t);
                pixels[i + 1] = (byte)(132 - 44 * t);
                pixels[i + 2] = (byte)(255 - 26 * t);
                pixels[i + 3] = 255;
            }
        }
        var png = ImageCodec.EncodePng(pixels, size, size);
        return new WindowIcon(new MemoryStream(png));
    }
}
