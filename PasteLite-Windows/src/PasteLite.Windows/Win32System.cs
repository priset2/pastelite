using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using Microsoft.Win32;
using PasteLite.Core;

namespace PasteLite.Windows;

/// <summary>前台应用的名字与路径，用来判断来源、执行"粘到终端转纯文本"规则。</summary>
public static class ForegroundApp
{
    public static (string? Name, string? Path) Current()
    {
        if (!Native.IsWindows) return (null, null);
        var window = Native.GetForegroundWindow();
        if (window == IntPtr.Zero) return (null, null);
        Native.GetWindowThreadProcessId(window, out var pid);
        if (pid <= 0) return (null, null);
        try
        {
            var process = Process.GetProcessById(pid);
            return (process.ProcessName, process.MainModule?.FileName);
        }
        catch
        {
            return (null, null);
        }
    }
}

/// <summary>模拟 Ctrl+V。先松掉可能按住的修饰键，避免"Ctrl+Shift+V 呼出面板后粘贴变成 Shift+V"。</summary>
public static class Win32Paster
{
    /// <summary>呼出面板前的那个窗口。面板自己的窗口会抢走焦点，粘回去之前要先把焦点还给它。</summary>
    public static IntPtr Target { get; private set; }

    /// <summary>在显示面板/队列之前调用，记住当前前台窗口。</summary>
    public static void Capture()
    {
        if (!Native.IsWindows) return;
        var window = Native.GetForegroundWindow();
        if (window != IntPtr.Zero) Target = window;
    }

    public static bool Paste()
    {
        if (!Native.IsWindows) return false;
        if (Target != IntPtr.Zero && Native.GetForegroundWindow() != Target)
        {
            Native.SetForegroundWindow(Target);
            System.Threading.Thread.Sleep(90);
        }
        Native.keybd_event((byte)Native.VK_SHIFT, 0, Native.KEYEVENTF_KEYUP, IntPtr.Zero);
        Native.keybd_event((byte)Native.VK_MENU, 0, Native.KEYEVENTF_KEYUP, IntPtr.Zero);
        System.Threading.Thread.Sleep(30);
        Native.keybd_event((byte)Native.VK_CONTROL, 0, 0, IntPtr.Zero);
        Native.keybd_event((byte)Native.VK_V, 0, 0, IntPtr.Zero);
        System.Threading.Thread.Sleep(20);
        Native.keybd_event((byte)Native.VK_V, 0, Native.KEYEVENTF_KEYUP, IntPtr.Zero);
        Native.keybd_event((byte)Native.VK_CONTROL, 0, Native.KEYEVENTF_KEYUP, IntPtr.Zero);
        return true;
    }
}

/// <summary>DPAPI：用当前用户的登录凭据加密 Secret 正文，密文只能在本机本账户解开。</summary>
public sealed class DpapiSecretProtector : ISecretProtector
{
    public byte[] Protect(byte[] plain)
    {
        if (!Native.IsWindows) return plain;
        return ProtectedData.Protect(plain, null, DataProtectionScope.CurrentUser);
    }

    public byte[]? Unprotect(byte[] cipher)
    {
        if (!Native.IsWindows) return cipher;
        try { return ProtectedData.Unprotect(cipher, null, DataProtectionScope.CurrentUser); }
        catch { return null; }
    }
}

/// <summary>开机自启：写 HKCU\...\Run，不需要管理员。</summary>
public static class StartupRegistration
{
    private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private const string ValueName = "PasteLite";

    public static bool IsEnabled()
    {
        if (!Native.IsWindows) return false;
        using var key = Registry.CurrentUser.OpenSubKey(RunKey, writable: false);
        return key?.GetValue(ValueName) is string;
    }

    public static void SetEnabled(bool enabled)
    {
        if (!Native.IsWindows) return;
        using var key = Registry.CurrentUser.OpenSubKey(RunKey, writable: true);
        if (key is null) return;
        if (enabled)
        {
            var exe = Environment.ProcessPath ?? "";
            key.SetValue(ValueName, $"\"{exe}\" --background");
        }
        else
        {
            key.DeleteValue(ValueName, throwOnMissingValue: false);
        }
    }
}
