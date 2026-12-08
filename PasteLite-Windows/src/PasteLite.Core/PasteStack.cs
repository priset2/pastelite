using System;
using System.Collections.Generic;
using System.Linq;

namespace PasteLite.Core;

public sealed class StackEntry
{
    public Guid ClipId { get; set; }
    public DateTimeOffset AddedAt { get; set; } = DateTimeOffset.Now;
    public StackEntry() { }
    public StackEntry(Guid clipId, DateTimeOffset? addedAt = null)
    {
        ClipId = clipId;
        AddedAt = addedAt ?? DateTimeOffset.Now;
    }
}

public enum StackPushResult { Added, Duplicate, Full }

/// <summary>粘贴队列：先进先出的一队卡片，粘贴一张出队一张，可调整顺序。</summary>
public sealed class PasteStack
{
    public const int DefaultCapacity = 20;

    public List<StackEntry> Entries { get; private set; } = new();
    public int Capacity { get; }

    public PasteStack(IEnumerable<StackEntry>? entries = null, int capacity = DefaultCapacity)
    {
        Capacity = Math.Max(1, capacity);
        Entries = entries?.Take(Capacity).ToList() ?? new List<StackEntry>();
    }

    public int Count => Entries.Count;
    public bool IsEmpty => Entries.Count == 0;
    public bool IsFull => Entries.Count >= Capacity;

    public int? PositionOf(Guid clipId)
    {
        var index = Entries.FindIndex(e => e.ClipId == clipId);
        return index < 0 ? null : index + 1;
    }

    public bool Contains(Guid clipId) => PositionOf(clipId) is not null;

    public StackPushResult Push(Guid clipId, DateTimeOffset? at = null)
    {
        if (Contains(clipId)) return StackPushResult.Duplicate;
        if (IsFull) return StackPushResult.Full;
        Entries.Add(new StackEntry(clipId, at));
        return StackPushResult.Added;
    }

    public bool Remove(Guid clipId)
    {
        var index = Entries.FindIndex(e => e.ClipId == clipId);
        if (index < 0) return false;
        Entries.RemoveAt(index);
        return true;
    }

    /// <summary>取队首并出队。</summary>
    public Guid? Take()
    {
        if (Entries.Count == 0) return null;
        var id = Entries[0].ClipId;
        Entries.RemoveAt(0);
        return id;
    }

    /// <summary>把卡片放到指定位置（0 起）；越界会被夹到两端。</summary>
    public void Move(Guid clipId, int targetIndex)
    {
        var index = Entries.FindIndex(e => e.ClipId == clipId);
        if (index < 0) return;
        var entry = Entries[index];
        Entries.RemoveAt(index);
        Entries.Insert(Math.Clamp(targetIndex, 0, Entries.Count), entry);
    }

    public void MoveUp(Guid clipId)
    {
        var index = Entries.FindIndex(e => e.ClipId == clipId);
        if (index > 0) Move(clipId, index - 1);
    }

    public void MoveDown(Guid clipId)
    {
        var index = Entries.FindIndex(e => e.ClipId == clipId);
        if (index >= 0 && index < Entries.Count - 1) Move(clipId, index + 1);
    }

    public void Clear() => Entries.Clear();

    /// <summary>把已删除的卡片从队列里摘掉（历史变化后调用）。</summary>
    public void RetainExisting(IEnumerable<Guid> ids)
    {
        var set = ids.ToHashSet();
        Entries.RemoveAll(e => !set.Contains(e.ClipId));
    }

    /// <summary>去重时卡片 id 变了：把队列里指向旧 id 的条目改挂到新 id。</summary>
    public void Remap(Guid oldId, Guid newId)
    {
        foreach (var entry in Entries.Where(e => e.ClipId == oldId))
            entry.ClipId = newId;
    }
}
