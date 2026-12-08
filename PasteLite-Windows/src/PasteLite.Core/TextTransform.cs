using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace PasteLite.Core;

public enum TransformGroup { Clean, Casing, Markup, Encoding, Date }

/// <summary>粘贴前的轻量文本变换，全部是纯函数。与 macOS 端 <c>TextTransform</c> 对齐。</summary>
public sealed class TextTransform
{
    public string Id { get; }
    public string Title { get; }
    public TransformGroup Group { get; }
    private readonly Func<string, string> _apply;

    private TextTransform(string id, string title, TransformGroup group, Func<string, string> apply)
    {
        Id = id; Title = title; Group = group; _apply = apply;
    }

    public string Apply(string input)
    {
        try { return _apply(input); }
        catch { return input; }
    }

    private static readonly Regex TagRegex = new("<[^>]+>", RegexOptions.Compiled);
    private static readonly Regex SpacesRegex = new("[\\t ]+", RegexOptions.Compiled);
    private static readonly Regex BlankLinesRegex = new("\\n{3,}", RegexOptions.Compiled);

    public static readonly IReadOnlyList<TextTransform> All = new List<TextTransform>
    {
        new("trim", "去掉首尾空白", TransformGroup.Clean,
            s => s.Trim()),
        new("stripHTML", "去掉 HTML 标签", TransformGroup.Clean,
            s => UnescapeHtml(TagRegex.Replace(s, "")).Replace('\u00A0', ' ')),
        new("collapseWhitespace", "合并多余空白", TransformGroup.Clean,
            s => BlankLinesRegex.Replace(SpacesRegex.Replace(s, " "), "\n\n")),
        new("stripInvisible", "去掉不可见字符", TransformGroup.Clean,
            s => new string(s.Where(c => !IsInvisible(c)).ToArray())),
        new("removeEmptyLines", "去掉空行", TransformGroup.Clean,
            s => LineOps(s, lines => lines.Where(l => l.Trim().Length > 0).ToList())),
        new("sortLines", "行排序", TransformGroup.Clean,
            s => LineOps(s, lines => lines.OrderBy(l => l, StringComparer.CurrentCulture).ToList())),
        new("uniqueLines", "去掉重复行", TransformGroup.Clean,
            s => LineOps(s, lines => lines.Distinct().ToList())),
        new("joinLines", "合并为一行", TransformGroup.Clean,
            s => string.Join(" ", s.Split('\n').Select(l => l.Trim()).Where(l => l.Length > 0))),
        new("cleanURL", "净化链接（去掉跟踪参数）", TransformGroup.Clean, CleanUrl),

        new("uppercase", "转为大写", TransformGroup.Casing, s => s.ToUpperInvariant()),
        new("lowercase", "转为小写", TransformGroup.Casing, s => s.ToLowerInvariant()),
        new("camelCase", "驼峰命名 (camelCase)", TransformGroup.Casing,
            s => LineOps(s, lines => lines.Select(l => Recase(l, "camel")).ToList())),
        new("snakeCase", "下划线命名 (snake_case)", TransformGroup.Casing,
            s => LineOps(s, lines => lines.Select(l => Recase(l, "snake")).ToList())),
        new("kebabCase", "短横线命名 (kebab-case)", TransformGroup.Casing,
            s => LineOps(s, lines => lines.Select(l => Recase(l, "kebab")).ToList())),
        new("titleCase", "词首大写 (Title Case)", TransformGroup.Casing,
            s => LineOps(s, lines => lines.Select(l => Recase(l, "title")).ToList())),
        new("toHalfWidth", "全角转半角", TransformGroup.Casing, ToHalfWidth),
        new("toSimplified", "繁体转简体", TransformGroup.Casing, s => ChineseVariant(s, toSimplified: true)),
        new("toTraditional", "简体转繁体", TransformGroup.Casing, s => ChineseVariant(s, toSimplified: false)),

        new("markdownQuote", "Markdown 引用", TransformGroup.Markup,
            s => string.Join("\n", s.Split('\n').Select(l => "> " + l))),
        new("markdownCode", "Markdown 代码块", TransformGroup.Markup, s => "```\n" + s + "\n```"),
        new("jsonPretty", "JSON 格式化", TransformGroup.Markup, s => Json(s, indented: true)),
        new("jsonMinify", "JSON 压缩", TransformGroup.Markup, s => Json(s, indented: false)),
        new("htmlEscape", "HTML 实体转义", TransformGroup.Markup, s =>
            s.Replace("&", "&amp;").Replace("<", "&lt;").Replace(">", "&gt;").Replace("\"", "&quot;")),
        new("htmlUnescape", "还原 HTML 实体", TransformGroup.Markup, UnescapeHtml),

        new("urlEncode", "URL 编码", TransformGroup.Encoding,
            s => Uri.EscapeDataString(s)),
        new("urlDecode", "URL 解码", TransformGroup.Encoding, s => Uri.UnescapeDataString(s.Replace('+', ' '))),
        new("base64Encode", "Base64 编码", TransformGroup.Encoding,
            s => Convert.ToBase64String(Encoding.UTF8.GetBytes(s))),
        new("base64Decode", "Base64 解码", TransformGroup.Encoding, Base64Decode),
        new("shellQuote", "Shell 转义", TransformGroup.Encoding, s => "'" + s.Replace("'", "'\\''") + "'"),
        new("md5", "MD5 摘要", TransformGroup.Encoding,
            s => Convert.ToHexString(MD5.HashData(Encoding.UTF8.GetBytes(s))).ToLowerInvariant()),
        new("sha256", "SHA-256 摘要", TransformGroup.Encoding,
            s => Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(s))).ToLowerInvariant()),

        new("timestampToDate", "时间戳转日期", TransformGroup.Date, TimestampToDate)
    };

    public static TextTransform? ById(string id) => All.FirstOrDefault(t => t.Id == id);

    // MARK: 辅助

    private static bool IsInvisible(char c) =>
        c is '\u200B' or '\u200C' or '\u200D' or '\u200E' or '\u200F' or '\u2060'
            or '\uFEFF' or '\u00AD' or '\u180E';

    private static string LineOps(string s, Func<List<string>, List<string>> op) =>
        string.Join("\n", op(s.Split('\n').ToList()));

    private static string CleanUrl(string input)
    {
        if (!Uri.TryCreate(input.Trim(), UriKind.Absolute, out var uri)) return input;
        var tracking = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        {
            "utm_source", "utm_medium", "utm_campaign", "utm_term", "utm_content",
            "spm", "from", "share_token", "share_from", "scene", "ref", "ref_src"
        };
        var query = uri.Query.TrimStart('?').Split('&', StringSplitOptions.RemoveEmptyEntries)
            .Where(pair => !tracking.Contains(pair.Split('=')[0]))
            .ToList();
        var builder = new StringBuilder();
        builder.Append(uri.GetLeftPart(UriPartial.Path));
        if (query.Count > 0) builder.Append('?').Append(string.Join("&", query));
        if (uri.Fragment.Length > 0) builder.Append(uri.Fragment);
        return builder.ToString();
    }

    private static string Recase(string line, string style)
    {
        var words = Words(line);
        if (words.Count == 0) return line;
        return style switch
        {
            "camel" => words[0].ToLowerInvariant() +
                       string.Concat(words.Skip(1).Select(w => char.ToUpperInvariant(w[0]) + w[1..].ToLowerInvariant())),
            "snake" => string.Join("_", words.Select(w => w.ToLowerInvariant())),
            "kebab" => string.Join("-", words.Select(w => w.ToLowerInvariant())),
            _ => string.Join(" ", words.Select(w => char.ToUpperInvariant(w[0]) + w[1..].ToLowerInvariant()))
        };
    }

    private static readonly char[] WordSeparators = " \t_-./|,;:()[]{}<>\"'".ToCharArray();

    /// <summary>拆词并拆开驼峰与「数字接字母」的边界：HTTPServer → HTTP / Server。</summary>
    public static List<string> Words(string text)
    {
        var result = new List<string>();
        foreach (var token in text.Split(WordSeparators, StringSplitOptions.RemoveEmptyEntries))
        {
            var current = new StringBuilder();
            char? previous = null;
            for (var i = 0; i < token.Length; i++)
            {
                var ch = token[i];
                var next = i + 1 < token.Length ? token[i + 1] : '\0';
                if (previous is not null && current.Length > 0)
                {
                    var startsNew =
                        (char.IsUpper(ch) && (char.IsLower(previous.Value) || char.IsDigit(previous.Value)))
                        || (char.IsUpper(ch) && char.IsUpper(previous.Value) && next != '\0' && char.IsLower(next))
                        || (char.IsLetter(ch) && char.IsDigit(previous.Value));
                    if (startsNew)
                    {
                        result.Add(current.ToString());
                        current.Clear();
                    }
                }
                current.Append(ch);
                previous = ch;
            }
            if (current.Length > 0) result.Add(current.ToString());
        }
        return result;
    }

    private static string ToHalfWidth(string input)
    {
        var builder = new StringBuilder(input.Length);
        foreach (var ch in input)
        {
            if (ch is >= '\uFF01' and <= '\uFF5E') builder.Append((char)(ch - 0xFEE0));
            else if (ch == '\u3000') builder.Append(' ');
            else builder.Append(ch);
        }
        return builder.ToString();
    }

    /// <summary>返回值不做完整繁简映射，只覆盖常用字，避免为一个变换引入大字典。</summary>
    private static string ChineseVariant(string input, bool toSimplified)
    {
        const string traditional = "臺灣體與為個們來時說會後點裏裡麼開關無東車龍馬鳥魚書見覺學國語門風頭長間問題經歷臺灣測試號碼變數網絡軟體硬體資訊連結興趣";
        const string simplified = "台湾体与为个们来时说会后点里里么开关无东车龙马鸟鱼书见觉学国语门风头长间问题经历台湾测试号码变数网络软体硬体资讯连结兴趣";
        var map = new Dictionary<char, char>();
        for (var i = 0; i < Math.Min(traditional.Length, simplified.Length); i++)
        {
            if (toSimplified) map[traditional[i]] = simplified[i];
            else map[simplified[i]] = traditional[i];
        }
        return new string(input.Select(c => map.GetValueOrDefault(c, c)).ToArray());
    }

    private static string Json(string input, bool indented)
    {
        try
        {
            using var doc = JsonDocument.Parse(input);
            return JsonSerializer.Serialize(doc.RootElement,
                new JsonSerializerOptions
                {
                    WriteIndented = indented,
                    Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping
                });
        }
        catch { return input; }
    }

    private static string Base64Decode(string input)
    {
        var compact = new string(input.Where(c => !char.IsWhiteSpace(c)).ToArray());
        try
        {
            var bytes = Convert.FromBase64String(compact);
            return Encoding.UTF8.GetString(bytes);
        }
        catch { return input; }
    }

    public static string UnescapeHtml(string input) => input
        .Replace("&nbsp;", " ").Replace("&lt;", "<").Replace("&gt;", ">")
        .Replace("&quot;", "\"").Replace("&#39;", "'").Replace("&amp;", "&");

    private static string TimestampToDate(string input)
    {
        var trimmed = input.Trim();
        if (trimmed.Length is not (10 or 13) || !trimmed.All(char.IsDigit)) return input;
        var seconds = trimmed.Length == 13 ? long.Parse(trimmed) / 1000.0 : double.Parse(trimmed);
        var time = DateTimeOffset.FromUnixTimeSeconds((long)seconds).ToLocalTime();
        return time.ToString("yyyy-MM-dd HH:mm:ss", CultureInfo.InvariantCulture);
    }

    /// <summary>把一段文本按顺序执行多个变换，供「转换并粘贴」链式使用。</summary>
    public static string ApplyAll(string input, IEnumerable<string> transformIds)
    {
        var result = input;
        foreach (var id in transformIds)
        {
            var transform = ById(id);
            if (transform is not null) result = transform.Apply(result);
        }
        return result;
    }
}
