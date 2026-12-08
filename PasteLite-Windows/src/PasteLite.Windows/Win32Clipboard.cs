using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using PasteLite.Core;

namespace PasteLite.Windows;

/// <summary>Win32 剪贴板读写。只在 Windows 上调用。</summary>
public static class Win32Clipboard
{
    private static uint _htmlFormat;
    private static uint _rtfFormat;
    private static uint _pngFormat;
    private static bool _formatsReady;

    /// <summary>本进程自己写剪贴板的时间点；一次写入会连发几条 CLIPBOARDUPDATE，短时间内一律忽略。</summary>
    private static long _selfWriteAt;

    internal static void MarkSelfWrite() => _selfWriteAt = Environment.TickCount64;

    internal static bool IsSelfWriteRecent() =>
        _selfWriteAt != 0 && Environment.TickCount64 - _selfWriteAt < 400;

    private static void EnsureFormats()
    {
        if (_formatsReady) return;
        _htmlFormat = Native.RegisterClipboardFormatW("HTML Format");
        _rtfFormat = Native.RegisterClipboardFormatW("Rich Text Format");
        _pngFormat = Native.RegisterClipboardFormatW("PNG");
        _formatsReady = true;
    }

    /// <summary>读一次剪贴板。返回空 payload 表示没有可用内容。</summary>
    public static ClipboardPayload Read(string? sourceName = null)
    {
        EnsureFormats();
        var payload = new ClipboardPayload { SourceName = sourceName };
        if (!Native.IsWindows) return payload;

        if (!OpenWithRetry()) return payload;
        try
        {
            if (Native.IsClipboardFormatAvailable(Native.CF_HDROP))
            {
                var files = ReadFiles();
                if (files.Count > 0)
                {
                    payload.FilePaths = files;
                    return payload;
                }
            }

            var png = ReadBytes(_pngFormat);
            if (png is { Length: > 8 })
            {
                if (ImageCodec.TryReadPngSize(png, out var w, out var h))
                {
                    payload.ImagePng = png;
                    payload.ImageWidth = w;
                    payload.ImageHeight = h;
                    return payload;
                }
            }

            var dib = ReadBytes(Native.CF_DIB);
            if (dib is { Length: > 40 })
            {
                if (ImageCodec.TryConvertDibToPng(dib, out var converted, out var w, out var h))
                {
                    payload.ImagePng = converted;
                    payload.ImageWidth = w;
                    payload.ImageHeight = h;
                    return payload;
                }
            }

            payload.Text = ReadUnicodeText();
            var html = ReadBytes(_htmlFormat);
            if (html is { Length: > 0 })
            {
                var fragment = HtmlFragment.Extract(Encoding.UTF8.GetString(html));
                if (!string.IsNullOrEmpty(fragment)) payload.Html = fragment;
            }
            var rtf = ReadBytes(_rtfFormat);
            if (rtf is { Length: > 0 }) payload.Rtf = Encoding.UTF8.GetString(rtf);
            return payload;
        }
        finally
        {
            Native.CloseClipboard();
        }
    }

    private static bool OpenWithRetry()
    {
        for (var attempt = 0; attempt < 8; attempt++)
        {
            if (Native.OpenClipboard(IntPtr.Zero) != IntPtr.Zero) return true;
            System.Threading.Thread.Sleep(8);
        }
        return false;
    }

    private static string? ReadUnicodeText()
    {
        if (!Native.IsClipboardFormatAvailable(Native.CF_UNICODETEXT)) return null;
        var handle = Native.GetClipboardData(Native.CF_UNICODETEXT);
        if (handle == IntPtr.Zero) return null;
        var pointer = Native.GlobalLock(handle);
        if (pointer == IntPtr.Zero) return null;
        try
        {
            return Marshal.PtrToStringUni(pointer);
        }
        finally
        {
            Native.GlobalUnlock(handle);
        }
    }

    private static byte[]? ReadBytes(uint format)
    {
        if (format == 0) return null;
        var handle = Native.GetClipboardData(format);
        if (handle == IntPtr.Zero) return null;
        var size = (int)Native.GlobalSize(handle);
        if (size <= 0) return null;
        var pointer = Native.GlobalLock(handle);
        if (pointer == IntPtr.Zero) return null;
        try
        {
            var buffer = new byte[size];
            Marshal.Copy(pointer, buffer, 0, size);
            return buffer;
        }
        finally
        {
            Native.GlobalUnlock(handle);
        }
    }

    private static List<string> ReadFiles()
    {
        var result = new List<string>();
        var handle = Native.GetClipboardData(Native.CF_HDROP);
        if (handle == IntPtr.Zero) return result;
        var count = Native.DragQueryFileW(handle, 0xFFFFFFFF, IntPtr.Zero, 0);
        for (var i = 0u; i < (uint)count; i++)
        {
            var length = Native.DragQueryFileW(handle, i, IntPtr.Zero, 0);
            if (length <= 0) continue;
            var buffer = Marshal.AllocHGlobal((length + 1) * 2);
            try
            {
                Native.DragQueryFileW(handle, i, buffer, (uint)(length + 1));
                result.Add(Marshal.PtrToStringUni(buffer) ?? "");
            }
            finally
            {
                Marshal.FreeHGlobal(buffer);
            }
        }
        result.RemoveAll(string.IsNullOrEmpty);
        return result;
    }

    // MARK: - 写

    public static void Write(ClipItem item, bool plainTextOnly = false)
    {
        if (!Native.IsWindows) return;
        MarkSelfWrite();
        EnsureFormats();
        if (!OpenWithRetry()) return;
        try
        {
            Native.EmptyClipboard();
            switch (item.Kind)
            {
                case ClipKind.Image:
                    WriteImage(item);
                    break;
                case ClipKind.File:
                    WriteFiles(item.FilePaths);
                    WriteTextToClipboard(string.Join("\n", item.FilePaths));
                    break;
                default:
                    if (!plainTextOnly && item.HtmlData is { Length: > 0 })
                        SetBytes(_htmlFormat, Encoding.UTF8.GetBytes(HtmlFragment.Build(
                            Encoding.UTF8.GetString(item.HtmlData))));
                    if (!plainTextOnly && item.RichTextData is { Length: > 0 })
                        SetBytes(_rtfFormat, item.RichTextData);
                    WriteTextToClipboard(item.Text ?? item.Body);
                    break;
            }
        }
        finally
        {
            Native.CloseClipboard();
        }
    }

    public static void WriteText(string text)
    {
        if (!Native.IsWindows) return;
        MarkSelfWrite();
        if (!OpenWithRetry()) return;
        try
        {
            Native.EmptyClipboard();
            WriteTextToClipboard(text);
        }
        finally
        {
            Native.CloseClipboard();
        }
    }

    private static void WriteImage(ClipItem item)
    {
        byte[]? png = null;
        if (item.ImageFileName is { Length: > 0 })
        {
            var path = Path.Combine(PasteLitePaths.Attachments, item.ImageFileName);
            if (File.Exists(path)) png = File.ReadAllBytes(path);
        }
        if (png is null) return;
        SetBytes(_pngFormat, png);
        if (ImageCodec.TryConvertPngToDib(png, out var dib))
            SetBytes(Native.CF_DIB, dib);
    }

    private static void WriteTextToClipboard(string text)
    {
        var bytes = Encoding.Unicode.GetBytes(text + "\0");
        var handle = Native.GlobalAlloc(Native.GMEM_MOVEABLE, bytes.Length);
        if (handle == IntPtr.Zero) return;
        var pointer = Native.GlobalLock(handle);
        if (pointer == IntPtr.Zero) { Native.GlobalFree(handle); return; }
        try
        {
            Marshal.Copy(bytes, 0, pointer, bytes.Length);
        }
        finally
        {
            Native.GlobalUnlock(handle);
        }
        if (Native.SetClipboardData(Native.CF_UNICODETEXT, handle) == IntPtr.Zero)
            Native.GlobalFree(handle);
    }

    private static void WriteFiles(List<string> paths)
    {
        if (paths.Count == 0) return;
        var strings = new StringBuilder();
        foreach (var path in paths) strings.Append(path).Append('\0');
        strings.Append('\0');
        var data = Encoding.Unicode.GetBytes(strings.ToString());
        var header = Marshal.SizeOf<Native.DROPFILES>();
        var total = header + data.Length;
        var handle = Native.GlobalAlloc(Native.GMEM_MOVEABLE | Native.GMEM_ZEROINIT, total);
        if (handle == IntPtr.Zero) return;
        var pointer = Native.GlobalLock(handle);
        if (pointer == IntPtr.Zero) { Native.GlobalFree(handle); return; }
        try
        {
            var drop = new Native.DROPFILES { pFiles = (uint)header, fWide = 1 };
            Marshal.StructureToPtr(drop, pointer, false);
            Marshal.Copy(data, 0, pointer + header, data.Length);
        }
        finally
        {
            Native.GlobalUnlock(handle);
        }
        if (Native.SetClipboardData(Native.CF_HDROP, handle) == IntPtr.Zero)
            Native.GlobalFree(handle);
    }

    private static void SetBytes(uint format, byte[] bytes)
    {
        if (format == 0 || bytes.Length == 0) return;
        var handle = Native.GlobalAlloc(Native.GMEM_MOVEABLE, bytes.Length);
        if (handle == IntPtr.Zero) return;
        var pointer = Native.GlobalLock(handle);
        if (pointer == IntPtr.Zero) { Native.GlobalFree(handle); return; }
        try
        {
            Marshal.Copy(bytes, 0, pointer, bytes.Length);
        }
        finally
        {
            Native.GlobalUnlock(handle);
        }
        if (Native.SetClipboardData(format, handle) == IntPtr.Zero)
            Native.GlobalFree(handle);
    }
}

/// <summary>Windows 的 "HTML Format" 带一段偏移头，写回时要重新算，读入时要剥掉。</summary>
public static class HtmlFragment
{
    public static string Extract(string raw)
    {
        var start = IndexOfOffset(raw, "StartFragment:");
        var end = IndexOfOffset(raw, "EndFragment:");
        if (start > 0 && end > start && end <= raw.Length)
            return raw[start..end].Trim();
        var bodyStart = raw.IndexOf("<", StringComparison.Ordinal);
        return bodyStart >= 0 ? raw[bodyStart..].Trim() : raw.Trim();
    }

    private static int IndexOfOffset(string raw, string key)
    {
        var index = raw.IndexOf(key, StringComparison.OrdinalIgnoreCase);
        if (index < 0) return -1;
        var valueStart = index + key.Length;
        var end = valueStart;
        while (end < raw.Length && char.IsDigit(raw[end])) end++;
        return end > valueStart ? int.Parse(raw[valueStart..end]) : -1;
    }

    /// <summary>把 HTML 片段包成 Windows 认可的 "HTML Format"。偏移按 UTF-8 字节计算。</summary>
    public static string Build(string fragment)
    {
        // 头部长度固定：每行偏移 10 位数字
        const string template =
            "Version:0.9\r\nStartHTML:{0}\r\nEndHTML:{1}\r\nStartFragment:{2}\r\nEndFragment:{3}\r\n";
        var headerLength = string.Format(template, "0000000000", "0000000000", "0000000000", "0000000000").Length;
        var prefix = "<html><body><!--StartFragment-->";
        var suffix = "<!--EndFragment--></body></html>";
        var body = prefix + fragment + suffix;

        var startHtml = headerLength;
        var startFragment = startHtml + Encoding.UTF8.GetByteCount(prefix);
        var endFragment = startFragment + Encoding.UTF8.GetByteCount(fragment);
        var endHtml = startHtml + Encoding.UTF8.GetByteCount(body);
        return string.Concat(
            $"Version:0.9\r\nStartHTML:{startHtml:D10}\r\nEndHTML:{endHtml:D10}\r\n",
            $"StartFragment:{startFragment:D10}\r\nEndFragment:{endFragment:D10}\r\n",
            body);
    }
}
