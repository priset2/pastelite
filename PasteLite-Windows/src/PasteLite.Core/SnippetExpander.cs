using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text;

namespace PasteLite.Core;

/// <summary>
/// 片段变量展开（纯函数）。与 macOS 端同语法：
/// {date} {date+7} {time} {datetime} {year} {weekday} {clipboard} {uuid} {ask:字段} {cursor}
/// </summary>
public static class SnippetExpander
{
    public const string CursorMarker = "\u001F";

    public static string Expand(string template, string? clipboard,
        IReadOnlyDictionary<string, string>? answers = null,
        DateTimeOffset? now = null)
    {
        var rendered = Render(template, clipboard, answers ?? new Dictionary<string, string>(),
            cursorMarker: null, now ?? DateTimeOffset.Now);
        return rendered;
    }

    /// <summary>片段里要填的空位，按出现顺序；重名的只算一次。</summary>
    public static List<string> Fields(string template)
    {
        var seen = new HashSet<string>();
        var result = new List<string>();
        foreach (var name in PlaceholderNames(template))
        {
            var label = FieldLabel(name);
            if (label is not null && seen.Add(label)) result.Add(label);
        }
        return result;
    }

    /// <summary>展开并把 {cursor} 换算成结果文本里的字符偏移。</summary>
    public static (string Text, int? CursorOffset) ExpandWithCursor(string template, string? clipboard,
        IReadOnlyDictionary<string, string>? answers = null, DateTimeOffset? now = null)
    {
        var rendered = Render(template, clipboard, answers ?? new Dictionary<string, string>(),
            cursorMarker: CursorMarker, now ?? DateTimeOffset.Now);
        var index = rendered.IndexOf(CursorMarker, StringComparison.Ordinal);
        if (index < 0) return (rendered, null);
        return (rendered.Replace(CursorMarker, ""), index);
    }

    private static string? FieldLabel(string name)
    {
        var parts = name.Split(':', 2);
        if (parts.Length < 2 || parts[0].Trim().ToLowerInvariant() != "ask") return null;
        var label = parts[1].Trim();
        return label.Length == 0 ? null : label;
    }

    private static IEnumerable<string> PlaceholderNames(string template)
    {
        var cursor = 0;
        while (true)
        {
            var open = template.IndexOf('{', cursor);
            if (open < 0) yield break;
            var close = template.IndexOf('}', open + 1);
            if (close < 0) yield break;
            yield return template[(open + 1)..close].Trim();
            cursor = close + 1;
        }
    }

    private static string Render(string template, string? clipboard,
        IReadOnlyDictionary<string, string> answers, string? cursorMarker, DateTimeOffset now)
    {
        var output = new StringBuilder(template.Length);
        var cursor = 0;
        while (true)
        {
            var open = template.IndexOf('{', cursor);
            if (open < 0) break;
            var close = template.IndexOf('}', open + 1);
            if (close < 0) break;
            output.Append(template, cursor, open - cursor);
            var name = template[(open + 1)..close].Trim();
            if (name.Equals("cursor", StringComparison.OrdinalIgnoreCase))
            {
                if (cursorMarker is not null) output.Append(cursorMarker);
            }
            else
            {
                var value = ValueFor(name, now, clipboard, answers);
                if (value is null) output.Append(template, open, close - open + 1);
                else output.Append(value);
            }
            cursor = close + 1;
        }
        output.Append(template, cursor, template.Length - cursor);
        return output.ToString();
    }

    private static string? ValueFor(string name, DateTimeOffset now, string? clipboard,
        IReadOnlyDictionary<string, string> answers)
    {
        var parts = name.Split(':', 2);
        var head = parts[0].Trim();
        var format = parts.Length > 1 ? parts[1].Trim() : null;

        if (head.Equals("ask", StringComparison.OrdinalIgnoreCase))
            return format is null ? null : answers.GetValueOrDefault(format, "");

        var baseName = head;
        var dayOffset = 0;
        var signIndex = head.IndexOfAny(new[] { '+', '-' });
        if (signIndex > 0)
        {
            var offsetText = head[(signIndex + 1)..];
            if (!int.TryParse(offsetText, out var offset)) return null;
            baseName = head[..signIndex].Trim();
            dayOffset = head[signIndex] == '-' ? -offset : offset;
        }
        var day = now.AddDays(dayOffset);

        string Show(DateTimeOffset date, string fallback) =>
            date.ToString(format ?? fallback, CultureInfo.InvariantCulture);

        switch (baseName.ToLowerInvariant())
        {
            case "date": return Show(day, "yyyy-MM-dd");
            case "time": return Show(now, "HH:mm");
            case "datetime": return Show(day, "yyyy-MM-dd HH:mm");
            case "year": return day.ToString("yyyy", CultureInfo.InvariantCulture);
            case "month": return day.ToString("MM", CultureInfo.InvariantCulture);
            case "day": return day.ToString("dd", CultureInfo.InvariantCulture);
            case "hour": return now.ToString("HH", CultureInfo.InvariantCulture);
            case "minute": return now.ToString("mm", CultureInfo.InvariantCulture);
            case "second": return now.ToString("ss", CultureInfo.InvariantCulture);
            case "weekday": return WeekdayName(day);
            case "uuid":
                var raw = Guid.NewGuid().ToString();
                return format switch
                {
                    "lower" => raw.ToLowerInvariant(),
                    "hex" => raw.Replace("-", "").ToLowerInvariant(),
                    _ => raw.ToUpperInvariant()
                };
            case "clipboard": return clipboard ?? "";
            default: return null;
        }
    }

    private static string WeekdayName(DateTimeOffset day) => day.DayOfWeek switch
    {
        DayOfWeek.Monday => "星期一",
        DayOfWeek.Tuesday => "星期二",
        DayOfWeek.Wednesday => "星期三",
        DayOfWeek.Thursday => "星期四",
        DayOfWeek.Friday => "星期五",
        DayOfWeek.Saturday => "星期六",
        _ => "星期日"
    };
}
