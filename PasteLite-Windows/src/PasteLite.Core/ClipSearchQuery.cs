using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;

namespace PasteLite.Core;

/// <summary>
/// 面板搜索语法：自由文本 + kind:/app:/before:/after:/pinned:/snippet: 操作符。
/// 例：<c>kind:image app:豆包 before:2026-12-01 发票</c>
/// </summary>
public sealed class ClipSearchQuery
{
    public string Text { get; set; } = "";
    public HashSet<ClipKind> Kinds { get; } = new();
    public string? AppNeedle { get; set; }
    public DateTimeOffset? Before { get; set; }
    public DateTimeOffset? After { get; set; }
    public bool PinnedOnly { get; set; }
    public bool SnippetsOnly { get; set; }

    public bool HasClipConstraint =>
        Kinds.Count > 0 || AppNeedle is not null || Before is not null || After is not null || PinnedOnly || SnippetsOnly;

    public static ClipSearchQuery Parse(string? raw, DateTimeOffset? now = null)
    {
        var query = new ClipSearchQuery();
        if (string.IsNullOrWhiteSpace(raw)) return query;
        var current = now ?? DateTimeOffset.Now;
        var textParts = new List<string>();
        foreach (var token in Tokenize(raw))
        {
            var colon = token.IndexOf(':');
            if (colon <= 0)
            {
                textParts.Add(token);
                continue;
            }
            var key = token[..colon].ToLowerInvariant();
            var value = token[(colon + 1)..].Trim();
            if (value.Length >= 2 && value.StartsWith('"') && value.EndsWith('"'))
                value = value[1..^1];
            switch (key)
            {
                case "kind" or "type" or "类型":
                    var kind = ClipKindExtensions.FromWire(value);
                    if (kind is null) textParts.Add(token); else query.Kinds.Add(kind.Value);
                    break;
                case "app" or "source" or "应用":
                    if (value.Length == 0) textParts.Add(token); else query.AppNeedle = value;
                    break;
                case "before" or "前":
                    var before = ParseDate(value, current, endOfDay: true);
                    if (before is null) textParts.Add(token); else query.Before = before;
                    break;
                case "after" or "后":
                    var after = ParseDate(value, current, endOfDay: false);
                    if (after is null) textParts.Add(token); else query.After = after;
                    break;
                case "pinned" or "置顶":
                    if (IsTrue(value)) query.PinnedOnly = true;
                    else if (IsFalse(value)) query.PinnedOnly = false;
                    else textParts.Add(token);
                    break;
                case "snippet" or "片段":
                    if (IsTrue(value)) query.SnippetsOnly = true; else textParts.Add(token);
                    break;
                default:
                    textParts.Add(token);
                    break;
            }
        }
        query.Text = string.Join(" ", textParts).Trim();
        return query;
    }

    private static bool IsTrue(string v) => v.ToLowerInvariant() is "1" or "true" or "yes" or "是";
    private static bool IsFalse(string v) => v.ToLowerInvariant() is "0" or "false" or "no" or "否";

    /// <summary>按空白拆词，双引号里的内容算一个词。</summary>
    public static IEnumerable<string> Tokenize(string raw)
    {
        var buffer = new System.Text.StringBuilder();
        var inQuote = false;
        foreach (var ch in raw)
        {
            if (ch == '"') { inQuote = !inQuote; buffer.Append(ch); continue; }
            if (!inQuote && char.IsWhiteSpace(ch))
            {
                if (buffer.Length > 0) { yield return buffer.ToString(); buffer.Clear(); }
                continue;
            }
            buffer.Append(ch);
        }
        if (buffer.Length > 0) yield return buffer.ToString();
    }

    /// <summary>支持 yyyy-MM-dd、yyyy/MM/dd、MM-dd、today/yesterday、Nd。</summary>
    public static DateTimeOffset? ParseDate(string raw, DateTimeOffset now, bool endOfDay)
    {
        var value = raw.Trim().ToLowerInvariant();
        DateTimeOffset day;
        switch (value)
        {
            case "today" or "今天":
                day = now.Date;
                break;
            case "yesterday" or "昨天":
                day = now.AddDays(-1).Date;
                break;
            default:
                if (value.EndsWith('d') && int.TryParse(value[..^1], out var days))
                {
                    day = now.AddDays(-days).Date;
                    break;
                }
                DateTime parsed;
                var normalized = value.Replace('/', '-').Replace('.', '-');
                if (!DateTime.TryParseExact(normalized, "yyyy-M-d", CultureInfo.InvariantCulture,
                        DateTimeStyles.None, out parsed))
                {
                    // 只有月日时补上今年，避免 .NET 把缺省年份当 0001
                    if (!DateTime.TryParseExact(normalized, "M-d", CultureInfo.InvariantCulture,
                            DateTimeStyles.None, out parsed))
                        return null;
                    parsed = new DateTime(now.Year, parsed.Month, parsed.Day);
                }
                day = new DateTimeOffset(parsed.Year, parsed.Month, parsed.Day, 0, 0, 0, now.Offset);
                break;
        }
        return endOfDay ? day.AddDays(1).AddTicks(-1) : day;
    }

    public sealed record Match(int Score, IReadOnlyList<(int Start, int Length)> Ranges, bool AllExact);

    /// <summary>不命中返回 null。</summary>
    public Match? MatchItem(ClipItem item)
    {
        if (Kinds.Count > 0 && !Kinds.Contains(item.Kind)) return null;
        if (PinnedOnly && !item.IsPinned) return null;
        if (SnippetsOnly && !item.Snippet) return null;
        if (AppNeedle is not null && !AppMatches(AppNeedle, item)) return null;
        if (Before is not null && item.CreatedAt >= Before) return null;
        if (After is not null && item.CreatedAt < After) return null;
        if (Text.Length == 0) return new Match(0, Array.Empty<(int, int)>(), true);
        return MatchTerms(Terms(Text), item.SearchableText);
    }

    public bool Matches(ClipItem item) => MatchItem(item) is not null;

    /// <summary>只用于动作卡片：有内容卡片专属筛选时直接排除。</summary>
    public Match? MatchAction(string searchableText)
    {
        if (HasClipConstraint) return null;
        if (Text.Length == 0) return new Match(0, Array.Empty<(int, int)>(), true);
        return MatchTerms(Terms(Text), searchableText);
    }

    private static bool AppMatches(string needle, ClipItem item)
    {
        var lower = needle.ToLowerInvariant();
        if ((item.SourceBundleId ?? "").ToLowerInvariant().Contains(lower)) return true;
        if (string.IsNullOrEmpty(item.SourceName)) return false;
        return item.SourceName.ToLowerInvariant().Contains(lower);
    }

    /// <summary>每个词都要命中（「发票 2026」能搜到「2026年发票」）。</summary>
    public static Match? MatchTerms(IEnumerable<string> terms, string haystack)
    {
        var list = terms.ToList();
        if (list.Count == 0) return null;
        var hay = haystack.ToLowerInvariant();
        var score = 0;
        var allExact = true;
        var ranges = new List<(int, int)>();
        foreach (var term in list)
        {
            var needle = term.ToLowerInvariant();
            var index = hay.IndexOf(needle, StringComparison.Ordinal);
            if (index >= 0)
            {
                score += index == 0 ? 95 : 80;
                ranges.Add((index, needle.Length));
                continue;
            }
            var fuzzy = FuzzyIndex(hay, needle);
            if (fuzzy < 0) return null;
            allExact = false;
            score += 40;
            ranges.Add((fuzzy, needle.Length));
        }
        return new Match(score, MergeRanges(ranges), allExact);
    }

    /// <summary>
    /// 容错：needle 的字符在 haystack 里按顺序出现，且首尾跨度不超过词长的 3 倍，
    /// 避免「发票」匹配到相隔几百字的两处同形字。
    /// </summary>
    private static int FuzzyIndex(string haystack, string needle)
    {
        if (needle.Length < 2) return -1;
        var spanLimit = needle.Length * 3 + 4;
        for (var start = 0; start < haystack.Length; start++)
        {
            if (haystack[start] != needle[0]) continue;
            var matched = 1;
            var index = start + 1;
            while (index < haystack.Length && index - start <= spanLimit)
            {
                if (haystack[index] == needle[matched])
                {
                    matched++;
                    if (matched == needle.Length) return start;
                }
                index++;
            }
        }
        return -1;
    }

    private static List<string> Terms(string text)
    {
        var result = new List<string>();
        foreach (var token in Tokenize(text))
        {
            var trimmed = token.Trim('"').Trim();
            if (trimmed.Length > 0) result.Add(trimmed);
        }
        return result;
    }

    private static IReadOnlyList<(int, int)> MergeRanges(List<(int Start, int Length)> ranges)
    {
        if (ranges.Count == 0) return Array.Empty<(int, int)>();
        var sorted = ranges.OrderBy(r => r.Start).ToList();
        var merged = new List<(int, int)> { sorted[0] };
        foreach (var range in sorted.Skip(1))
        {
            var last = merged[^1];
            if (range.Start <= last.Item1 + last.Item2)
            {
                var end = Math.Max(last.Item1 + last.Item2, range.Start + range.Length);
                merged[^1] = (last.Item1, end - last.Item1);
            }
            else merged.Add(range);
        }
        return merged;
    }
}
