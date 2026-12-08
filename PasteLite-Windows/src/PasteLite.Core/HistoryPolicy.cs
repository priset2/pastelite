using System;
using System.Collections.Generic;
using System.Linq;

namespace PasteLite.Core;

/// <summary>
/// 历史记录的插入、去重与限额策略（纯函数，便于测试）。与 macOS 端 <c>HistoryPolicy</c> 同规则。
/// </summary>
public sealed class HistoryPolicy
{
    public int Limit { get; }
    /// <summary>保留天数；0 表示不按时间淘汰。置顶卡片不受影响。</summary>
    public int RetentionDays { get; }

    public HistoryPolicy(int limit, int retentionDays = 0)
    {
        Limit = Math.Max(1, limit);
        RetentionDays = Math.Max(0, retentionDays);
    }

    /// <summary>插入新条目：置顶；内容相同的旧条目被取代；随后按保留时长与限额淘汰。</summary>
    public List<ClipItem> Insert(ClipItem item, IEnumerable<ClipItem> items, DateTimeOffset? now = null)
    {
        var result = items.ToList();
        var existingIndex = result.FindIndex(x => x.HasSameContent(item));
        if (existingIndex >= 0)
        {
            var existing = result[existingIndex];
            result.RemoveAt(existingIndex);
            result.Insert(0, Merge(existing, item));
        }
        else
        {
            result.Insert(0, item);
        }
        return Trim(result, now);
    }

    /// <summary>从最旧的非置顶项开始淘汰；超过保留时长的非置顶项一并淘汰。</summary>
    public List<ClipItem> Trim(IEnumerable<ClipItem> items, DateTimeOffset? now = null)
    {
        var current = now ?? DateTimeOffset.Now;
        var result = RetentionDays > 0
            ? items.Where(x => !IsExpired(x, current)).ToList()
            : items.ToList();
        while (result.Count > Limit)
        {
            var index = result.FindLastIndex(x => !x.IsPinned);
            if (index < 0) break;
            result.RemoveAt(index);
        }
        return result;
    }

    public bool IsExpired(ClipItem item, DateTimeOffset now)
    {
        var cutoff = RetentionCutoff(now);
        if (cutoff is null || item.IsPinned) return false;
        return item.CreatedAt < cutoff;
    }

    public DateTimeOffset? RetentionCutoff(DateTimeOffset now) =>
        RetentionDays > 0 ? now.AddDays(-RetentionDays) : null;

    /// <summary>
    /// 重新复制已有内容：内容与来源取新条目，身份用新条目 id，
    /// 但 Secret / 置顶 / 板块 / 片段是用户整理的结果，沿用旧条目。
    /// </summary>
    public static ClipItem Merge(ClipItem existing, ClipItem item)
    {
        var categories = existing.CategoryList.ToList();
        foreach (var id in item.CategoryList.Where(id => !categories.Contains(id))) categories.Add(id);
        var merged = item.Clone();
        merged.IsPinned = item.IsPinned || existing.IsPinned;
        merged.CategoryIds = categories.Count == 0 ? null : categories;
        merged.OcrText = item.OcrText ?? existing.OcrText;
        merged.IsSecret = (item.Secret || existing.Secret) ? true : null;
        merged.IsSnippet = (item.Snippet || existing.Snippet) ? true : null;
        merged.SecretPayload = item.SecretPayload ?? existing.SecretPayload;
        merged.UseCount = item.UseCount ?? existing.UseCount;
        merged.LastUsedAt = item.LastUsedAt ?? existing.LastUsedAt;
        return merged;
    }
}
