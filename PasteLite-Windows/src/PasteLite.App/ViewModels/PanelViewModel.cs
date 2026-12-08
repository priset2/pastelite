using System;
using System.Collections.Generic;
using System.Collections.ObjectModel;
using System.ComponentModel;
using System.IO;
using System.Linq;
using System.Runtime.CompilerServices;
using Avalonia.Media;
using Avalonia.Media.Imaging;
using PasteLite.App.Views;
using PasteLite.Core;

namespace PasteLite.App.ViewModels;

public class Observable : INotifyPropertyChanged
{
    public event PropertyChangedEventHandler? PropertyChanged;

    protected void Raise([CallerMemberName] string? name = null) =>
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));

    protected bool Set<T>(ref T field, T value, [CallerMemberName] string? name = null)
    {
        if (EqualityComparer<T>.Default.Equals(field, value)) return false;
        field = value;
        Raise(name);
        return true;
    }
}

/// <summary>面板里一张卡的展示数据。把 Core 的模型翻译成界面要的字段。</summary>
public sealed class CardItemViewModel : Observable
{
    public CardItemViewModel(CardEntry entry, string attachmentDirectory, DateTimeOffset now)
    {
        Entry = entry;
        TimeText = entry.Item?.RelativeTimeText(now) ?? "动作";
        GlyphPath = GlyphPaths.Text;
        switch (entry.Kind)
        {
            case EntryKind.Content:
            {
                var item = entry.Item!;
                Glyph = item.Kind.Glyph();
                GlyphPath = GlyphPaths.For(item.Kind);
                Title = item.IsPinned ? item.Headline.ToUpperInvariant() : item.Headline;
                KindLabel = item.SourceName ?? item.Kind.Title();
                Body = item.DisplayBody;
                Footer = item.Footer;
                Accent = BrushFor(item.Kind);
                AccentTint = Tint(Accent);
                IsPinned = item.IsPinned;
                IsSecret = item.Secret;
                IsSnippet = item.Snippet;
                if (item.Kind == ClipKind.Image && item.ImageFileName is { Length: > 0 })
                {
                    var path = Path.Combine(attachmentDirectory, item.ImageFileName);
                    Thumbnail = LoadThumbnail(path);
                }
                if (item.Kind == ClipKind.Color && item.ColorHex is { Length: > 0 })
                    ColorSwatch = Brush.Parse(item.ColorHex);
                break;
            }
            case EntryKind.ActionDefinition:
            {
                var definition = entry.Definition!;
                Glyph = definition.Symbol;
                GlyphPath = GlyphPaths.Bolt;
                Title = definition.Title;
                KindLabel = definition.Category;
                Body = definition.Hint ?? (definition.Parameter?.Name ?? "执行");
                Footer = definition.Parameter?.Text(definition.Parameter.DefaultValue) ?? "执行";
                Accent = Brush.Parse("#FF9F0A");
                AccentTint = Tint(Accent);
                IsAction = true;
                break;
            }
            default:
            {
                var card = entry.Instance!;
                Glyph = "\uE945";
                GlyphPath = GlyphPaths.Bolt;
                Title = card.Title;
                KindLabel = "已执行";
                Body = "粘贴这张卡 = 再执行一次";
                Footer = card.DisplayValue;
                Accent = Brush.Parse("#FF9F0A");
                AccentTint = Tint(Accent);
                IsAction = true;
                break;
            }
        }
    }

    public CardEntry Entry { get; }
    public string Glyph { get; }
    public string GlyphPath { get; } = GlyphPaths.Text;
    public string Title { get; }
    public string KindLabel { get; }
    public string Body { get; }
    public string Footer { get; }
    public string TimeText { get; }
    public IBrush Accent { get; }
    public IBrush AccentTint { get; } = Brush.Parse("#148E8E93");
    public bool IsPinned { get; }
    public bool IsSecret { get; }
    public bool IsSnippet { get; }
    public bool IsAction { get; }
    public Bitmap? Thumbnail { get; }
    public IBrush? ColorSwatch { get; }
    public bool HasThumbnail => Thumbnail is not null;
    public bool ShowColorSwatch => ColorSwatch is not null;
    public bool HasFooter => !string.IsNullOrEmpty(Footer);

    private bool _isSelected;
    public bool IsSelected
    {
        get => _isSelected;
        set => Set(ref _isSelected, value);
    }

    public string Badge
    {
        get
        {
            if (IsSecret) return "锁定";
            if (IsSnippet) return "片段";
            if (IsPinned) return "置顶";
            return "";
        }
    }

    public bool ShowBadge => Badge.Length > 0;

    private static Bitmap? LoadThumbnail(string path)
    {
        try
        {
            if (!File.Exists(path)) return null;
            using var stream = File.OpenRead(path);
            var bitmap = new Bitmap(stream);
            // 缩略图按最长边 320 解码，避免大图占内存
            if (bitmap.PixelSize.Width > 320 || bitmap.PixelSize.Height > 320)
                return bitmap;
            return bitmap;
        }
        catch { return null; }
    }

    private static IBrush Tint(IBrush brush)
    {
        var color = (brush as ISolidColorBrush)?.Color ?? Colors.Gray;
        return new SolidColorBrush(Color.FromArgb(0x1F, color.R, color.G, color.B));
    }

    private static IBrush BrushFor(ClipKind kind) => kind switch
    {
        ClipKind.Text => Brush.Parse("#8E8E93"),
        ClipKind.Link => Brush.Parse("#0A84FF"),
        ClipKind.RichText => Brush.Parse("#5E5CE6"),
        ClipKind.Color => Brush.Parse("#FF375F"),
        ClipKind.Image => Brush.Parse("#30D158"),
        ClipKind.Pdf => Brush.Parse("#FF9F0A"),
        ClipKind.File => Brush.Parse("#64D2FF"),
        _ => Brush.Parse("#8E8E93")
    };

    /// <summary>选中卡片时更新徽标以外的视觉状态。</summary>
    public void Sync()
    {
        Raise(nameof(IsSelected));
    }
}

public sealed class ChipViewModel
{
    public ChipViewModel(string label, int count, bool isActive, PanelFilter filter, string? categoryId = null)
    {
        Label = label;
        Count = count;
        IsActive = isActive;
        Filter = filter;
        CategoryId = categoryId;
    }

    public string Label { get; }
    public int Count { get; }
    public bool IsActive { get; }
    public PanelFilter Filter { get; }
    public string? CategoryId { get; }
    public string Display => Count > 0 ? $"{Label} {Count}" : Label;
}

public sealed class PanelViewModel : Observable
{
    private readonly HistoryService _service;
    private readonly string _attachmentDirectory;
    private string _search = "";
    private PanelFilter _filter = PanelFilter.All;
    private string? _categoryFilter;
    private int _selectedIndex = -1;

    public PanelViewModel(HistoryService service, string attachmentDirectory)
    {
        _service = service;
        _attachmentDirectory = attachmentDirectory;
        _service.Changed += Refresh;
    }

    public ObservableCollection<CardItemViewModel> Cards { get; } = new();
    public ObservableCollection<ChipViewModel> Chips { get; } = new();

    public string Search
    {
        get => _search;
        set
        {
            if (Set(ref _search, value))
            {
                _selectedIndex = -1;
                Refresh();
            }
        }
    }

    public string? CategoryFilter => _categoryFilter;

    public string EmptyHint
    {
        get
        {
            if (Cards.Count > 0) return "";
            if (_search.Length > 0) return $"没有匹配「{_search}」的卡片";
            return _service.Items.Count == 0 ? "复制点什么，卡片会出现在这里" : "这个板块还是空的";
        }
    }

    public bool IsEmpty => Cards.Count == 0;

    public CardItemViewModel? SelectedCard =>
        _selectedIndex >= 0 && _selectedIndex < Cards.Count ? Cards[_selectedIndex] : null;

    public int SelectedIndex
    {
        get => _selectedIndex;
        set
        {
            var clamped = Cards.Count == 0 ? -1 : Math.Clamp(value, 0, Cards.Count - 1);
            if (_selectedIndex == clamped) return;
            _selectedIndex = clamped;
            for (var i = 0; i < Cards.Count; i++) Cards[i].IsSelected = i == clamped;
            Raise(nameof(SelectedIndex));
            Raise(nameof(SelectedCard));
        }
    }

    public void Refresh()
    {
        var query = ClipSearchQuery.Parse(_search);
        var entries = _service.Query(_search, _filter);
        if (_categoryFilter is not null)
            entries = entries.Where(e => e.Item?.CategoryList.Contains(_categoryFilter) == true).ToList();

        var previousId = SelectedCard?.Entry.ClipId;
        Cards.Clear();
        var now = DateTimeOffset.Now;
        foreach (var entry in entries.Take(120))
            Cards.Add(new CardItemViewModel(entry, _attachmentDirectory, now));

        RebuildChips();

        var index = previousId is null ? -1 : Cards.ToList().FindIndex(c => c.Entry.ClipId == previousId);
        _selectedIndex = index;
        for (var i = 0; i < Cards.Count; i++) Cards[i].IsSelected = i == index;
        Raise(nameof(SelectedIndex));
        Raise(nameof(SelectedCard));
        Raise(nameof(IsEmpty));
        Raise(nameof(EmptyHint));
    }

    private void RebuildChips()
    {
        Chips.Clear();
        Chips.Add(new ChipViewModel("全部", _service.Items.Count, _filter == PanelFilter.All && _categoryFilter is null,
            PanelFilter.All));
        foreach (var kind in new[] { ClipKind.Text, ClipKind.Link, ClipKind.Image, ClipKind.File })
        {
            var filter = kind switch
            {
                ClipKind.Text => PanelFilter.Text,
                ClipKind.Link => PanelFilter.Link,
                ClipKind.Image => PanelFilter.Image,
                _ => PanelFilter.File
            };
            var count = _service.CountFor(filter);
            Chips.Add(new ChipViewModel(kind.Title(), count, _filter == filter && _categoryFilter is null, filter));
        }
        Chips.Add(new ChipViewModel("置顶", _service.CountFor(PanelFilter.Pinned),
            _filter == PanelFilter.Pinned && _categoryFilter is null, PanelFilter.Pinned));
        var snippets = _service.CountFor(PanelFilter.Snippets);
        if (snippets > 0)
            Chips.Add(new ChipViewModel("片段", snippets, _filter == PanelFilter.Snippets && _categoryFilter is null,
                PanelFilter.Snippets));
        Chips.Add(new ChipViewModel("动作", 0, _filter == PanelFilter.Actions, PanelFilter.Actions));

        foreach (var category in _service.Categories)
        {
            var count = _service.Items.Count(i => i.CategoryList.Contains(category.Id));
            Chips.Add(new ChipViewModel(category.Name, count, _categoryFilter == category.Id,
                PanelFilter.All, category.Id));
        }
    }

    public void SelectChip(ChipViewModel chip)
    {
        _categoryFilter = chip.CategoryId;
        _filter = chip.Filter;
        _selectedIndex = -1;
        Refresh();
    }

    public void MoveSelection(int delta)
    {
        if (Cards.Count == 0) return;
        var target = _selectedIndex < 0 ? (delta > 0 ? 0 : Cards.Count - 1) : _selectedIndex + delta;
        SelectedIndex = Math.Clamp(target, 0, Cards.Count - 1);
    }

    public bool PasteSelected(bool plainText = false)
    {
        var selected = SelectedCard;
        if (selected is null) return false;
        switch (selected.Entry.Kind)
        {
            case EntryKind.Content:
                return _service.Paste(selected.Entry.Item!, targetApp: null, forcePlainText: plainText);
            case EntryKind.ActionDefinition:
                return _service.Execute(selected.Entry.Definition!, selected.Entry.Definition!.Parameter?.DefaultValue);
            default:
                return _service.Execute(selected.Entry.Instance!);
        }
    }

    public void CopySelected(bool plainText = false)
    {
        var selected = SelectedCard;
        if (selected?.Entry.Item is not { } item) return;
        _service.Copy(item, plainText);
    }

    public void DeleteSelected()
    {
        var selected = SelectedCard;
        if (selected?.Entry.Item is not { } item) return;
        _service.Delete(item.Id);
    }

    public void TogglePinSelected()
    {
        var selected = SelectedCard;
        if (selected?.Entry.Item is not { } item) return;
        _service.TogglePin(item.Id);
    }
}
