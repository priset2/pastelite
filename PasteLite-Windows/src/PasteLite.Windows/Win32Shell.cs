using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Threading;
using PasteLite.Core;

namespace PasteLite.Windows;

/// <summary>
/// 一个隐藏窗口 + 独立消息线程，承载剪贴板监听、全局热键和托盘图标。
/// 三者都需要窗口句柄和消息循环，放在同一个线程里最省资源。
/// </summary>
public sealed class Win32Shell : IClipboardService, IHotkeyHost, ITrayHost, IDisposable
{
    private const int TrayCallbackMessage = Native.WM_APP + 1;
    private const int TrayMenuOpen = 1;
    private const int TrayMenuSettings = 2;
    private const int TrayMenuQuit = 3;

    private readonly object _gate = new();
    private readonly Dictionary<int, Action> _hotkeys = new();
    private readonly ManualResetEventSlim _ready = new(false);
    private Native.WndProcDelegate? _proc;
    private Thread? _thread;
    private IntPtr _hwnd;
    private bool _disposed;
    private Timer? _debounce;
    private bool _trayInstalled;
    private string _trayTooltip = "PasteLite";
    private Action? _openPanel;
    private Action? _openSettings;
    private Action? _quit;
    private int _nextHotkeyId = 1;
    private uint _taskbarCreated;

    /// <summary>平台层已经把消息循环跑起来；失败时抛出，App 可以回退到无监听模式。</summary>
    public void Start()
    {
        if (!Native.IsWindows) return;
        _thread = new Thread(ThreadMain)
        {
            IsBackground = true,
            Name = "PasteLite.MessageLoop"
        };
        _thread.SetApartmentState(ApartmentState.STA);
        _thread.Start();
        if (!_ready.Wait(TimeSpan.FromSeconds(3)))
            throw new InvalidOperationException("无法启动消息循环");
    }

    private void ThreadMain()
    {
        _proc = WindowProc;
        var instance = Native.GetConsoleWindow();
        var className = "PasteLiteMessageWindow";
        var windowClass = new Native.WNDCLASSEX
        {
            cbSize = Marshal.SizeOf<Native.WNDCLASSEX>(),
            lpfnWndProc = Marshal.GetFunctionPointerForDelegate(_proc),
            hInstance = instance,
            lpszClassName = className
        };
        Native.RegisterClassW(ref windowClass);
        _hwnd = Native.CreateWindowExW(0, className, "PasteLite", unchecked((int)0x80000000),
            0, 0, 0, 0, IntPtr.Zero, IntPtr.Zero, instance, IntPtr.Zero);
        if (_hwnd == IntPtr.Zero)
        {
            _ready.Set();
            return;
        }
        Native.AddClipboardFormatListener(_hwnd);
        _taskbarCreated = Native.RegisterWindowMessageW("TaskbarCreated");
        _ready.Set();

        while (Native.GetMessageW(out var message, IntPtr.Zero, 0, 0) > 0)
        {
            Native.TranslateMessage(ref message);
            Native.DispatchMessageW(ref message);
        }

        Native.RemoveClipboardFormatListener(_hwnd);
        lock (_gate)
        {
            foreach (var id in _hotkeys.Keys) Native.UnregisterHotKey(_hwnd, id);
            _hotkeys.Clear();
        }
    }

    private IntPtr WindowProc(IntPtr hwnd, uint message, IntPtr wParam, IntPtr lParam)
    {
        if (message == Native.WM_CLIPBOARDUPDATE)
        {
            if (Win32Clipboard.IsSelfWriteRecent()) return IntPtr.Zero;
            ScheduleRead();
            return IntPtr.Zero;
        }
        if (message == Native.WM_HOTKEY)
        {
            Action? action;
            lock (_gate) _hotkeys.TryGetValue(wParam.ToInt32(), out action);
            action?.Invoke();
            return IntPtr.Zero;
        }
        if (message == TrayCallbackMessage)
        {
            var code = lParam.ToInt64() & 0xFFFF;
            if (code is Native.WM_LBUTTONUP or 0x0203 /* WM_LBUTTONDBLCLK */)
            {
                _openPanel?.Invoke();
                return IntPtr.Zero;
            }
            if (code == Native.WM_RBUTTONUP)
            {
                ShowTrayMenu();
                return IntPtr.Zero;
            }
            return IntPtr.Zero;
        }
        if (message == _taskbarCreated && _taskbarCreated != 0)
        {
            _trayInstalled = false;
            if (_openPanel is not null) Install(_trayTooltip, _openPanel!, _openSettings!, _quit!);
            return IntPtr.Zero;
        }
        if (message == Native.WM_DESTROY)
        {
            Native.PostQuitMessage(0);
            return IntPtr.Zero;
        }
        return Native.DefWindowProc(hwnd, message, wParam, lParam);
    }

    private void ScheduleRead()
    {
        _debounce?.Dispose();
        // 一次复制会连发多条 WM_CLIPBOARDUPDATE；等 150ms 收尾再读，避免重复入历史
        _debounce = new Timer(_ => CaptureNow(), null, 150, Timeout.Infinite);
    }

    private void CaptureNow()
    {
        try
        {
            var (name, path) = ForegroundApp.Current();
            var payload = Win32Clipboard.Read(name);
            payload.SourcePath = path;
            if (payload.IsEmpty) return;
            Changed?.Invoke(this, payload);
        }
        catch { /* 剪贴板被占用时静默丢弃这一轮 */ }
    }

    public ClipboardPayload Read() => Win32Clipboard.Read(ForegroundApp.Current().Name);

    public void Write(ClipItem item, bool plainTextOnly = false) => Win32Clipboard.Write(item, plainTextOnly);

    public void WriteText(string text) => Win32Clipboard.WriteText(text);

    public event EventHandler<ClipboardPayload>? Changed;

    // MARK: - 热键

    public bool TryRegister(string accelerator, Action callback, out string? error)
    {
        error = null;
        if (!Native.IsWindows) { error = "仅支持 Windows"; return false; }
        if (!HotkeySpec.TryParse(accelerator, out var modifiers, out var key, out error)) return false;
        if (_hwnd == IntPtr.Zero) { error = "消息窗口未就绪"; return false; }
        int id;
        lock (_gate)
        {
            id = _nextHotkeyId++;
            if (!Native.RegisterHotKey(_hwnd, id, modifiers | Native.MOD_NOREPEAT, key))
            {
                error = "热键被其它程序占用";
                return false;
            }
            _hotkeys[id] = callback;
        }
        return true;
    }

    public void UnregisterAll()
    {
        lock (_gate)
        {
            foreach (var id in _hotkeys.Keys) Native.UnregisterHotKey(_hwnd, id);
            _hotkeys.Clear();
        }
    }

    // MARK: - 托盘

    public void Install(string tooltip, Action openPanel, Action openSettings, Action quit)
    {
        if (!Native.IsWindows) return;
        _trayTooltip = tooltip;
        _openPanel = openPanel;
        _openSettings = openSettings;
        _quit = quit;
        if (_hwnd == IntPtr.Zero) return;

        var data = NewTrayData();
        if (!_trayInstalled)
        {
            var ok = Native.Shell_NotifyIconW(Native.NIM_ADD, ref data);
            _trayInstalled = ok;
        }
        else
        {
            Native.Shell_NotifyIconW(Native.NIM_MODIFY, ref data);
        }
    }

    public void SetTooltip(string tooltip)
    {
        if (!Native.IsWindows) return;
        _trayTooltip = tooltip;
        if (_trayInstalled)
        {
            var data = NewTrayData();
            Native.Shell_NotifyIconW(Native.NIM_MODIFY, ref data);
        }
    }

    public void Remove()
    {
        if (!Native.IsWindows || _hwnd == IntPtr.Zero) return;
        var data = NewTrayData();
        Native.Shell_NotifyIconW(Native.NIM_DELETE, ref data);
        _trayInstalled = false;
    }

    private Native.NOTIFYICONDATA NewTrayData() => new()
    {
        cbSize = Marshal.SizeOf<Native.NOTIFYICONDATA>(),
        hWnd = _hwnd,
        uID = 1,
        uFlags = Native.NIF_MESSAGE | Native.NIF_ICON | Native.NIF_TIP,
        uCallbackMessage = TrayCallbackMessage,
        hIcon = Native.LoadIconW(IntPtr.Zero, (IntPtr)32512),
        szTip = _trayTooltip.Length > 127 ? _trayTooltip[..127] : _trayTooltip,
        szInfo = "",
        szInfoTitle = ""
    };

    private void ShowTrayMenu()
    {
        if (_hwnd == IntPtr.Zero) return;
        var menu = Native.CreatePopupMenu();
        Native.AppendMenuW(menu, 0, TrayMenuOpen, "打开粘贴面板");
        Native.AppendMenuW(menu, 0, TrayMenuSettings, "设置…");
        Native.AppendMenuW(menu, 0x00000800 /* MF_SEPARATOR */, 0, "-");
        Native.AppendMenuW(menu, 0, TrayMenuQuit, "退出 PasteLite");
        Native.GetCursorPos(out var point);
        Native.SetForegroundWindow(_hwnd);
        var command = Native.TrackPopupMenu(menu,
            Native.TPM_RETURNCMD | Native.TPM_RIGHTBUTTON, point.X, point.Y, 0, _hwnd, IntPtr.Zero);
        Native.DestroyMenu(menu);
        switch (command)
        {
            case TrayMenuOpen: _openPanel?.Invoke(); break;
            case TrayMenuSettings: _openSettings?.Invoke(); break;
            case TrayMenuQuit: _quit?.Invoke(); break;
        }
    }

    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        if (!Native.IsWindows) return;
        Remove();
        if (_hwnd != IntPtr.Zero) Native.PostMessageW(_hwnd, Native.WM_DESTROY, IntPtr.Zero, IntPtr.Zero);
    }
}

/// <summary>热键文案解析："Ctrl+Shift+V"、"Alt+Space"、"Win+P"。</summary>
public static class HotkeySpec
{
    public static bool TryParse(string accelerator, out uint modifiers, out uint virtualKey, out string? error)
    {
        modifiers = 0;
        virtualKey = 0;
        error = null;
        if (string.IsNullOrWhiteSpace(accelerator))
        {
            error = "热键为空";
            return false;
        }
        var parts = accelerator.Split('+', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
        string? key = null;
        foreach (var part in parts)
        {
            switch (part.ToLowerInvariant())
            {
                case "ctrl" or "control": modifiers |= Native.MOD_CONTROL; break;
                case "shift": modifiers |= Native.MOD_SHIFT; break;
                case "alt": modifiers |= Native.MOD_ALT; break;
                case "win" or "meta" or "cmd": modifiers |= Native.MOD_WIN; break;
                default: key = part; break;
            }
        }
        if (key is null)
        {
            error = "缺少主键";
            return false;
        }
        var vk = KeyToVirtualKey(key);
        if (vk == 0)
        {
            error = $"不认识的按键 {key}";
            return false;
        }
        virtualKey = vk;
        if (modifiers == 0)
        {
            error = "至少需要一个修饰键";
            return false;
        }
        return true;
    }

    private static uint KeyToVirtualKey(string key)
    {
        var normalized = key.ToUpperInvariant();
        if (normalized.Length == 1)
        {
            var ch = normalized[0];
            if (ch is >= 'A' and <= 'Z') return ch;
            if (ch is >= '0' and <= '9') return ch;
        }
        return normalized switch
        {
            "SPACE" => 0x20,
            "ENTER" or "RETURN" => 0x0D,
            "TAB" => 0x09,
            "ESC" or "ESCAPE" => 0x1B,
            "BACKSPACE" => 0x08,
            "LEFT" => 0x25,
            "UP" => 0x26,
            "RIGHT" => 0x27,
            "DOWN" => 0x28,
            "F1" => 0x70, "F2" => 0x71, "F3" => 0x72, "F4" => 0x73,
            "F5" => 0x74, "F6" => 0x75, "F7" => 0x76, "F8" => 0x77,
            "F9" => 0x78, "F10" => 0x79, "F11" => 0x7A, "F12" => 0x7B,
            _ => 0
        };
    }

    /// <summary>把热键显示成 Windows 习惯的写法。</summary>
    public static string ToDisplay(string accelerator) => accelerator
        .Replace("Ctrl", "Ctrl", StringComparison.OrdinalIgnoreCase)
        .Replace("Control", "Ctrl", StringComparison.OrdinalIgnoreCase)
        .Replace("+", " + ", StringComparison.Ordinal)
        .Replace("Win", "Win", StringComparison.OrdinalIgnoreCase);
}
