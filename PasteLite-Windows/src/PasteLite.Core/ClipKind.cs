using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;

namespace PasteLite.Core;

/// <summary>剪贴板条目类型，与 macOS 端 <c>ClipKind</c> 一一对应。</summary>
public enum ClipKind
{
    Text,
    Link,
    RichText,
    Color,
    Image,
    Pdf,
    File
}

public static class ClipKindExtensions
{
    public static string ToWire(this ClipKind kind) => kind switch
    {
        ClipKind.Text => "text",
        ClipKind.Link => "link",
        ClipKind.RichText => "richText",
        ClipKind.Color => "color",
        ClipKind.Image => "image",
        ClipKind.Pdf => "pdf",
        ClipKind.File => "file",
        _ => "text"
    };

    public static ClipKind? FromWire(string? raw)
    {
        if (string.IsNullOrWhiteSpace(raw)) return null;
        return raw.Trim().ToLowerInvariant() switch
        {
            "text" => ClipKind.Text,
            "link" => ClipKind.Link,
            "richtext" => ClipKind.RichText,
            "color" => ClipKind.Color,
            "image" => ClipKind.Image,
            "pdf" => ClipKind.Pdf,
            "file" => ClipKind.File,
            _ => null
        };
    }

    public static string Title(this ClipKind kind) => kind switch
    {
        ClipKind.Text => "文本",
        ClipKind.Link => "链接",
        ClipKind.RichText => "富文本",
        ClipKind.Color => "颜色",
        ClipKind.Image => "图片",
        ClipKind.Pdf => "PDF",
        ClipKind.File => "文件",
        _ => "文本"
    };

    public static bool IsSyncable(this ClipKind kind) => kind != ClipKind.File;

    /// <summary>卡片左侧的图标字形（用 Segoe Fluent Icons 的码位，非 Windows 上回退成文字）。</summary>
    public static string Glyph(this ClipKind kind) => kind switch
    {
        ClipKind.Text => "\uE8A5",
        ClipKind.Link => "\uE71B",
        ClipKind.RichText => "\uE8D2",
        ClipKind.Color => "\uE790",
        ClipKind.Image => "\uEB9F",
        ClipKind.Pdf => "\uE8A5",
        ClipKind.File => "\uE8B7",
        _ => "\uE8A5"
    };
}
