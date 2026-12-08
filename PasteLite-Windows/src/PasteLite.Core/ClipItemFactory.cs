using System;
using System.Collections.Generic;
using System.Linq;

namespace PasteLite.Core;

/// <summary>一次剪贴板读取的结果：平台层填好，Core 负责转成 <see cref="ClipItem"/>。</summary>
public sealed class ClipboardPayload
{
    public string? Text { get; set; }
    public string? Html { get; set; }
    public string? Rtf { get; set; }
    public byte[]? ImagePng { get; set; }
    public int ImageWidth { get; set; }
    public int ImageHeight { get; set; }
    public List<string> FilePaths { get; set; } = new();
    public string? ColorHex { get; set; }
    /// <summary>来源进程名，例如 Doubao.exe / WindowsTerminal.exe。</summary>
    public string? SourceName { get; set; }
    public string? SourcePath { get; set; }
    /// <summary>密码管理器标记的 transient / concealed 内容，不入历史。</summary>
    public bool ShouldIgnore { get; set; }

    public bool IsEmpty =>
        string.IsNullOrEmpty(Text) && ImagePng is null && FilePaths.Count == 0 && ColorHex is null;
}

/// <summary>把平台层的原始格式转成卡片。类型判断顺序与 macOS 端一致：文件 &gt; 图片 &gt; 颜色 &gt; 链接 &gt; 富文本 &gt; 文本。</summary>
public static class ClipItemFactory
{
    public static ClipItem? Create(ClipboardPayload payload, Guid? id = null, DateTimeOffset? now = null)
    {
        if (payload.ShouldIgnore || payload.IsEmpty) return null;
        var item = new ClipItem
        {
            Id = id ?? Guid.NewGuid(),
            CreatedAt = now ?? DateTimeOffset.Now,
            SourceName = payload.SourceName,
            SourceBundleId = payload.SourcePath
        };

        if (payload.FilePaths.Count > 0)
        {
            item.Kind = ClipKind.File;
            item.FilePaths = new List<string>(payload.FilePaths);
            return item;
        }
        if (payload.ImagePng is { Length: > 0 })
        {
            item.Kind = ClipKind.Image;
            item.ImageWidth = payload.ImageWidth;
            item.ImageHeight = payload.ImageHeight;
            item.ContentDigest = ContentHash.Sha256(payload.ImagePng);
            return item;
        }
        if (!string.IsNullOrWhiteSpace(payload.ColorHex))
        {
            item.Kind = ClipKind.Color;
            item.ColorHex = payload.ColorHex;
            return item;
        }

        var text = payload.Text ?? "";
        if (UrlMiner.IsPureUrlList(text, out _) && !string.IsNullOrWhiteSpace(text))
        {
            // 纯链接列表保持为文本卡，由面板决定是否拆成多张链接卡
            item.Kind = ClipKind.Link;
            item.UrlString = text.Trim().Split('\n')[0].Trim();
            item.Text = text;
            return item;
        }
        if (LooksLikeUrl(text))
        {
            item.Kind = ClipKind.Link;
            item.UrlString = text.Trim();
            item.Text = text;
            return item;
        }
        // Windows 上浏览器与 Office 复制都会带 HTML / RTF；带格式就按富文本存，粘贴时原样还原
        if (!string.IsNullOrEmpty(payload.Html) || !string.IsNullOrEmpty(payload.Rtf))
        {
            item.Kind = ClipKind.RichText;
            item.Text = text;
            item.HtmlData = payload.Html is null ? null : System.Text.Encoding.UTF8.GetBytes(payload.Html);
            item.RichTextData = payload.Rtf is null ? null : System.Text.Encoding.UTF8.GetBytes(payload.Rtf);
            return item;
        }
        if (string.IsNullOrEmpty(text)) return null;
        item.Kind = ClipKind.Text;
        item.Text = text;
        return item;
    }

    public static bool LooksLikeUrl(string? text)
    {
        if (string.IsNullOrWhiteSpace(text)) return false;
        var trimmed = text.Trim();
        if (trimmed.Contains('\n') || trimmed.Contains(' ')) return false;
        if (!Uri.TryCreate(trimmed, UriKind.Absolute, out var uri)) return false;
        return uri.Scheme is "http" or "https" or "mailto" or "ftp";
    }

    /// <summary>复制多条链接时拆成多张链接卡。</summary>
    public static List<ClipItem> SplitLinks(string text, string? sourceName = null)
    {
        var urls = UrlMiner.Extract(text);
        return urls.Select(url => new ClipItem
        {
            Kind = ClipKind.Link,
            UrlString = url,
            Text = url,
            SourceName = sourceName
        }).ToList();
    }
}

public static class ContentHash
{
    public static string Sha256(byte[] data) =>
        Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(data)).ToLowerInvariant();
}
