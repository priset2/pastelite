using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text.RegularExpressions;

namespace PasteLite.Core;

/// <summary>相对时间文案：刚刚 / 3 分钟前 / 昨天 14:30 / 12月3日。</summary>
public static class RelativeTime
{
    public static string Format(DateTimeOffset time, DateTimeOffset now, string language = "zh-CN")
    {
        var delta = now - time;
        var culture = CultureInfo.GetCultureInfo(language);
        if (delta.TotalSeconds < 45) return "刚刚";
        if (delta.TotalMinutes < 60) return $"{(int)delta.TotalMinutes} 分钟前";
        if (time.Date == now.Date) return $"今天 {time.ToString("HH:mm", culture)}";
        if (time.Date == now.AddDays(-1).Date) return $"昨天 {time.ToString("HH:mm", culture)}";
        if (delta.TotalDays < 7) return $"{time.ToString("dddd", culture)} {time.ToString("HH:mm", culture)}";
        if (time.Year == now.Year) return time.ToString("M月d日", culture);
        return time.ToString("yyyy年M月d日", culture);
    }
}

/// <summary>统计汇总：累计 / 今日 / 近 7 天、类型分布、活跃时段、来源应用排行。</summary>
public sealed class UsageStats
{
    public int Total { get; private set; }
    public int Today { get; private set; }
    public int LastSevenDays { get; private set; }
    public Dictionary<ClipKind, int> ByKind { get; } = new();
    public int[] ByHour { get; } = new int[24];
    public List<KeyValuePair<string, int>> TopSources { get; private set; } = new();
    public List<KeyValuePair<string, int>> TopActions { get; private set; } = new();

    public static UsageStats Compute(IEnumerable<ClipItem> items, IEnumerable<ActionCard> actions,
        DateTimeOffset? now = null)
    {
        var current = now ?? DateTimeOffset.Now;
        var stats = new UsageStats();
        foreach (var item in items)
        {
            stats.Total++;
            if (item.CreatedAt.Date == current.Date) stats.Today++;
            if (item.CreatedAt >= current.AddDays(-7)) stats.LastSevenDays++;
            stats.ByKind[item.Kind] = stats.ByKind.GetValueOrDefault(item.Kind) + 1;
            if (item.CreatedAt.Date == current.Date) stats.ByHour[item.CreatedAt.Hour]++;
            if (!string.IsNullOrEmpty(item.SourceName))
                stats.TopSources.Add(new(item.SourceName!, 1));
        }
        stats.TopSources = stats.TopSources
            .GroupBy(pair => pair.Key, StringComparer.OrdinalIgnoreCase)
            .Select(group => new KeyValuePair<string, int>(group.Key, group.Sum(pair => pair.Value)))
            .OrderByDescending(pair => pair.Value)
            .Take(5)
            .ToList();

        stats.TopActions = actions
            .GroupBy(a => a.Title)
            .Select(group => new KeyValuePair<string, int>(group.Key, group.Sum(a => a.UseCount ?? 1)))
            .OrderByDescending(pair => pair.Value)
            .Take(5)
            .ToList();
        return stats;
    }

    /// <summary>当天 24 小时里最活跃的小时，用于文案「你最常在 15 点复制」。</summary>
    public int BusiestHour => ByHour.Length == 0 ? 0 : Array.IndexOf(ByHour, ByHour.Max());

    public double AveragePerDay(int days = 7) => days <= 0 ? 0 : Math.Round(LastSevenDays / (double)days, 1);

    public static string KindName(ClipKind kind) => kind.Title();
}

/// <summary>从一段文本里挖出所有链接（换行、逗号、竖线、空格分隔都算）。</summary>
public static class UrlMiner
{
    private static readonly Regex UrlRegex = new(
        @"(?:https?://|www\.)[^\s，。、；：""'<>()\[\]{}|\\^`]+",
        RegexOptions.Compiled | RegexOptions.IgnoreCase);

    public static List<string> Extract(string? text)
    {
        if (string.IsNullOrWhiteSpace(text)) return new List<string>();
        var result = new List<string>();
        foreach (Match match in UrlRegex.Matches(text))
        {
            var url = match.Value.TrimEnd('.', ',', ';', ':', '!', '?', ')', ']', '"', '\'');
            if (url.StartsWith("www.", StringComparison.OrdinalIgnoreCase)) url = "https://" + url;
            if (!Uri.TryCreate(url, UriKind.Absolute, out _)) continue;
            if (!result.Contains(url, StringComparer.OrdinalIgnoreCase)) result.Add(url);
        }
        return result;
    }

    /// <summary>整段内容是否「只有链接」：一行一个链接，或逗号/竖线分隔，没有别的话。</summary>
    public static bool IsPureUrlList(string? text, out List<string> urls)
    {
        urls = new List<string>();
        if (string.IsNullOrWhiteSpace(text)) return false;
        var lines = text.Split('\n', StringSplitOptions.RemoveEmptyEntries)
            .Select(l => l.Trim()).Where(l => l.Length > 0).ToList();
        if (lines.Count == 0) return false;
        foreach (var line in lines)
        {
            var pieces = line.Split(new[] { ',', '，', '|', ' ', '\t' }, StringSplitOptions.RemoveEmptyEntries)
                .Select(p => p.Trim()).Where(p => p.Length > 0).ToList();
            if (pieces.Count == 0) return false;
            foreach (var piece in pieces)
            {
                var normalized = piece.StartsWith("www.", StringComparison.OrdinalIgnoreCase)
                    ? "https://" + piece : piece;
                if (!Uri.TryCreate(normalized, UriKind.Absolute, out var uri) ||
                    (uri.Scheme != "http" && uri.Scheme != "https")) return false;
                urls.Add(normalized);
            }
        }
        return urls.Count > 1;
    }

    public static string HostOf(string? url)
    {
        if (string.IsNullOrWhiteSpace(url)) return "";
        return Uri.TryCreate(url, UriKind.Absolute, out var uri) ? uri.Host : url;
    }
}
