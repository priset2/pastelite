using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;

namespace PasteLite.Core;

/// <summary>
/// 一条剪贴板历史。字段与 macOS 端 <c>ClipItem</c> 对齐，JSON 用 camelCase，
/// 目的之一是将来的备份能在两端互相导入。
/// </summary>
public sealed class ClipItem
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public DateTimeOffset CreatedAt { get; set; } = DateTimeOffset.Now;
    public ClipKind Kind { get; set; } = ClipKind.Text;

    /// <summary>文本内容（链接类型同时保存原始字符串）。</summary>
    public string? Text { get; set; }

    /// <summary>链接地址。</summary>
    public string? UrlString { get; set; }

    /// <summary>图片：存放在附件目录中的文件名与像素尺寸。</summary>
    public string? ImageFileName { get; set; }
    public int? ImageWidth { get; set; }
    public int? ImageHeight { get; set; }

    /// <summary>富文本：保留的 RTF / HTML 原始数据，粘贴时原样还原。</summary>
    public byte[]? RichTextData { get; set; }
    public byte[]? HtmlData { get; set; }

    /// <summary>颜色：sRGB 十六进制，如 #FF8800。</summary>
    public string? ColorHex { get; set; }

    /// <summary>PDF：附件文件名与页数。</summary>
    public string? PdfFileName { get; set; }
    public int? PdfPageCount { get; set; }

    /// <summary>文件：绝对路径列表。</summary>
    public List<string> FilePaths { get; set; } = new();

    /// <summary>内容摘要（SHA-256），图片与 PDF 去重用。</summary>
    public string? ContentDigest { get; set; }

    public string? SourceBundleId { get; set; }
    public string? SourceName { get; set; }

    /// <summary>置顶：不会被限额淘汰。</summary>
    public bool IsPinned { get; set; }

    /// <summary>所属板块（可多选）。</summary>
    public List<string>? CategoryIds { get; set; }

    /// <summary>图片 OCR 文本，参与搜索。</summary>
    public string? OcrText { get; set; }

    public bool? IsSecret { get; set; }
    public bool? IsSnippet { get; set; }

    /// <summary>Secret 内容在磁盘上的密文；内存中为明文，落盘前加密。</summary>
    public byte[]? SecretPayload { get; set; }

    public int? UseCount { get; set; }
    public DateTimeOffset? LastUsedAt { get; set; }

    public List<string> CategoryList => CategoryIds ?? new List<string>();
    public bool Secret => IsSecret ?? false;
    public bool Snippet => IsSnippet ?? false;
    public int TimesUsed => UseCount ?? 0;

    /// <summary>卡片上可以展示的正文；Secret 卡片默认遮罩。</summary>
    public string DisplayBody => Secret ? "••••••••" : Body;

    /// <summary>片段变量展开。</summary>
    public string ExpandedSnippetText(string? clipboard) =>
        Snippet && Text is not null ? SnippetExpander.Expand(Text, clipboard) : Text ?? string.Empty;

    /// <summary>和另一张卡片内容相同（去重时逐字段比较，不拼字符串）。</summary>
    public bool HasSameContent(ClipItem other)
    {
        if (Kind != other.Kind) return false;
        return Kind switch
        {
            ClipKind.Text => Text == other.Text,
            ClipKind.Link => (UrlString ?? Text) == (other.UrlString ?? other.Text),
            ClipKind.RichText => RichTextData is not null || other.RichTextData is not null
                ? SameBytes(RichTextData, other.RichTextData)
                : HtmlData is not null || other.HtmlData is not null
                    ? SameBytes(HtmlData, other.HtmlData)
                    : Text == other.Text,
            ClipKind.Color => string.Equals(ColorHex, other.ColorHex, StringComparison.OrdinalIgnoreCase),
            ClipKind.Image => (ContentDigest ?? ImageFileName) == (other.ContentDigest ?? other.ImageFileName),
            ClipKind.Pdf => (ContentDigest ?? PdfFileName) == (other.ContentDigest ?? other.PdfFileName),
            ClipKind.File => FilePaths.SequenceEqual(other.FilePaths),
            _ => false
        };
    }

    private static bool SameBytes(byte[]? a, byte[]? b)
    {
        if (a is null || b is null) return a is null && b is null;
        return a.AsSpan().SequenceEqual(b);
    }

    /// <summary>用于去重、同步与墓碑的内容指纹。</summary>
    public string Fingerprint => Kind switch
    {
        ClipKind.Text => "text:" + (Text ?? ""),
        ClipKind.Link => "link:" + (UrlString ?? Text ?? ""),
        ClipKind.RichText => "rich:" + Convert.ToBase64String(RichTextData ?? HtmlData ?? Array.Empty<byte>()),
        ClipKind.Color => "color:" + (ColorHex ?? ""),
        ClipKind.Image => "image:" + (ContentDigest ?? ImageFileName ?? ""),
        ClipKind.Pdf => "pdf:" + (ContentDigest ?? PdfFileName ?? ""),
        ClipKind.File => "file:" + string.Join("|", FilePaths),
        _ => "text:" + (Text ?? "")
    };

    public string Headline => Kind == ClipKind.File
        ? (FilePaths.Count == 1 ? "1 个文件" : $"{FilePaths.Count} 个文件")
        : Kind.Title();

    /// <summary>卡片正文（预览用）。</summary>
    public string Body => Kind switch
    {
        ClipKind.Text => Text ?? "",
        ClipKind.Link => UrlString ?? Text ?? "",
        ClipKind.RichText => Text ?? "",
        ClipKind.Color => ColorHex ?? "",
        ClipKind.Image => "",
        ClipKind.Pdf => PdfFileName is null ? "" : Path.GetFileName(PdfFileName),
        ClipKind.File => string.Join("\n", FilePaths.Select(Path.GetFileName)),
        _ => ""
    };

    /// <summary>卡片底部说明：字数 / 尺寸 / 文件所在目录。</summary>
    public string Footer => Kind switch
    {
        ClipKind.Text => (Text?.Length ?? 0) > 0 ? $"{Text!.Length} 个字符" : "",
        ClipKind.Link => Uri.TryCreate(UrlString ?? Text, UriKind.Absolute, out var uri) ? uri.Host : (UrlString ?? ""),
        ClipKind.RichText => (Text?.Length ?? 0) > 0 ? $"{Text!.Length} 个字符 · 保留格式" : "保留格式",
        ClipKind.Color => ColorHex ?? "",
        ClipKind.Image => ImageWidth is not null && ImageHeight is not null ? $"{ImageWidth} × {ImageHeight}" : "",
        ClipKind.Pdf => PdfPageCount is not null ? $"{PdfPageCount} 页" : "PDF 文档",
        ClipKind.File => FilePaths.Count > 0 ? Path.GetDirectoryName(FilePaths[0]) ?? "" : "",
        _ => ""
    };

    /// <summary>便于搜索的全文；Secret 卡片不把正文交给搜索索引。</summary>
    public string SearchableText
    {
        get
        {
            var extra = SearchableFooter;
            if (Secret)
                return string.Join("\n", new[] { Headline, extra, SourceName ?? "" });
            return string.Join("\n", new[] { Body, extra, SourceName ?? "", OcrText ?? "" });
        }
    }

    public string SearchableFooter => Kind switch
    {
        ClipKind.Text => "",
        ClipKind.RichText => (Text?.Length ?? 0) > 0 ? "保留格式" : Footer,
        _ => Footer
    };

    public static ClipItem NewText(string text, string? sourceName = null) =>
        new() { Kind = ClipKind.Text, Text = text, SourceName = sourceName };

    public ClipItem Clone()
    {
        var copy = (ClipItem)MemberwiseClone();
        copy.FilePaths = new List<string>(FilePaths);
        copy.CategoryIds = CategoryIds is null ? null : new List<string>(CategoryIds);
        return copy;
    }

    /// <summary>标记为已使用（粘贴次数与最近使用时间）。</summary>
    public void MarkUsed(DateTimeOffset? now = null)
    {
        UseCount = TimesUsed + 1;
        LastUsedAt = now ?? DateTimeOffset.Now;
    }

    /// <summary>用于界面显示的一行摘要，卡片正文按空白折叠。</summary>
    public string PreviewLine(int limit = 160)
    {
        var body = DisplayBody.Replace("\r", "").Replace('\n', ' ').Trim();
        while (body.Contains("  ")) body = body.Replace("  ", " ");
        return body.Length <= limit ? body : body[..limit];
    }

    /// <summary>本地化时间：刚刚 / 3 分钟前 / 昨天 14:30。</summary>
    public string RelativeTimeText(DateTimeOffset? now = null) =>
        RelativeTime.Format(CreatedAt, now ?? DateTimeOffset.Now, "zh-CN");
}
