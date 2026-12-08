using System;
using System.Collections.Generic;
using System.Linq;

namespace PasteLite.Core;

public enum EntryKind { Content, ActionDefinition, ActionInstance }

/// <summary>面板里的一张卡：内容卡、动作定义卡，或一条执行过的动作实例。</summary>
public sealed class CardEntry
{
    public EntryKind Kind { get; init; }
    public ClipItem? Item { get; init; }
    public ActionDefinition? Definition { get; init; }
    public ActionCard? Instance { get; init; }
    public int Score { get; init; }
    public bool AllExact { get; init; } = true;

    public Guid? ClipId => Item?.Id ?? Instance?.Id;

    public static CardEntry ForItem(ClipItem item, ClipSearchQuery.Match? match = null) => new()
    {
        Kind = EntryKind.Content,
        Item = item,
        Score = match?.Score ?? 0,
        AllExact = match?.AllExact ?? true
    };

    public static CardEntry ForDefinition(ActionDefinition definition, ClipSearchQuery.Match? match = null) => new()
    {
        Kind = EntryKind.ActionDefinition,
        Definition = definition,
        Score = match?.Score ?? 0,
        AllExact = match?.AllExact ?? true
    };

    public static CardEntry ForInstance(ActionCard instance) => new()
    {
        Kind = EntryKind.ActionInstance,
        Instance = instance,
        Score = 0
    };
}

/// <summary>
/// 应用的大脑：把纯逻辑（策略、搜索、规则、动作）和平台能力（剪贴板、持久化）接起来。
/// 平台能力全部通过接口注入，所以这一层可以在任意系统上跑单元测试。
/// </summary>
public sealed class HistoryService
{
    private readonly IHistoryStorage _storage;
    private readonly IClipboardService _clipboard;
    private readonly IPaster _paster;
    private readonly ISecretProtector _secrets;
    private List<ClipItem> _items = new();
    private List<ActionCard> _actionCards = new();
    private List<ClipCategory> _categories = new();
    private List<AutomationRule> _rules = new();
    private PasteStack _stack = new();

    private readonly Dictionary<string, IActionModule> _modules = new();
    private List<ActionDefinition> _definitions = new();

    public HistoryService(IHistoryStorage storage, IClipboardService clipboard, IPaster paster,
        ISecretProtector secrets, AttachmentStore attachments)
    {
        _storage = storage;
        _clipboard = clipboard;
        _paster = paster;
        _secrets = secrets;
        Attachments = attachments;
        Settings = new AppSettings();
    }

    public AttachmentStore Attachments { get; }
    public AppSettings Settings { get; private set; }
    public HistoryPolicy Policy { get; private set; } = new(400, 30);

    public IReadOnlyList<ClipItem> Items => _items;
    public IReadOnlyList<ActionCard> ActionCards => _actionCards;
    public IReadOnlyList<ClipCategory> Categories => _categories;
    public IReadOnlyList<AutomationRule> Rules => _rules;
    public PasteStack Stack => _stack;
    public IReadOnlyList<ActionDefinition> Definitions => _definitions;

    public event Action? Changed;

    // MARK: - 生命周期

    public void Load()
    {
        Settings = _storage.LoadSettings();
        Policy = new HistoryPolicy(Settings.HistoryLimit, Settings.RetentionDays);
        _items = Policy.Trim(_storage.LoadItems());
        _actionCards = _storage.LoadActions().Take(60).ToList();
        _categories = _storage.LoadCategories();
        _rules = _storage.LoadRules();
        if (_rules.Count == 0) _rules = DefaultRules.Create();
        var stackEntries = _storage.LoadStack();
        _stack = new PasteStack(stackEntries);
        _stack.RetainExisting(_items.Select(i => i.Id));
        RaiseChanged();
    }

    public void Save()
    {
        _storage.SaveItems(_items);
        _storage.SaveActions(_actionCards);
        _storage.SaveCategories(_categories);
        _storage.SaveRules(_rules);
        _storage.SaveStack(_stack.Entries);
        _storage.SaveSettings(Settings);
    }

    public void RegisterModule(IActionModule module)
    {
        foreach (var definition in module.Definitions) _modules[definition.Id] = module;
        _definitions = _modules.Values
            .SelectMany(m => m.Definitions)
            .GroupBy(d => d.Id)
            .Select(group => group.First())
            .OrderBy(d => d.Category, StringComparer.CurrentCulture)
            .ThenBy(d => d.Title, StringComparer.CurrentCulture)
            .ToList();
        RaiseChanged();
    }

    public void ApplySettings(AppSettings settings)
    {
        Settings = settings;
        Policy = new HistoryPolicy(settings.HistoryLimit, settings.RetentionDays);
        _items = Policy.Trim(_items);
        RaiseChanged();
    }

    // MARK: - 采集

    /// <summary>剪贴板有新内容：应用规则、去重、限量、按需入队。</summary>
    public ClipItem? Capture(ClipboardPayload payload)
    {
        if (payload.ShouldIgnore) return null;
        if (Settings.IsAppExcluded(payload.SourceName)) return null;
        var item = ClipItemFactory.Create(payload);
        if (item is null) return null;

        if (item.Kind == ClipKind.Image && payload.ImagePng is { Length: > 0 })
        {
            item.ImageFileName = Attachments.SavePng(payload.ImagePng, item.Id);
        }

        ApplyArchiveRules(item);

        var before = _items.FirstOrDefault(i => i.HasSameContent(item));
        var result = Policy.Insert(item, _items);
        _items = result;
        var stored = _items.FirstOrDefault(i => i.Id == item.Id) ?? item;

        if (before is not null && before.Id != stored.Id)
            _stack.Remap(before.Id, stored.Id);
        if (Settings.AutoCollectStack) _stack.Push(stored.Id);

        _stack.RetainExisting(_items.Select(i => i.Id));
        RaiseChanged();
        return stored;
    }

    private void ApplyArchiveRules(ClipItem item)
    {
        foreach (var rule in _rules.Where(r => r.Kind == RuleKinds.AutoArchive && r.Matches(item.SourceName)))
        {
            if (string.IsNullOrWhiteSpace(rule.CategoryName)) continue;
            var category = EnsureCategory(rule.CategoryName);
            var ids = item.CategoryList;
            if (!ids.Contains(category.Id)) ids.Add(category.Id);
            item.CategoryIds = ids;
            item.IsPinned = true;
        }
    }

    // MARK: - 查询

    public List<CardEntry> Query(string? search, PanelFilter filter = PanelFilter.All)
    {
        var query = ClipSearchQuery.Parse(search);
        var entries = new List<CardEntry>();

        if (filter != PanelFilter.Actions)
        {
            foreach (var item in _items)
            {
                if (!MatchesFilter(item, filter)) continue;
                var match = query.MatchItem(item);
                if (match is null) continue;
                entries.Add(CardEntry.ForItem(item, match));
            }
            entries.Sort((a, b) => b.Score.CompareTo(a.Score));
        }

        if (filter == PanelFilter.All || filter == PanelFilter.Actions)
        {
            foreach (var card in _actionCards.Where(c => !query.HasClipConstraint))
                entries.Add(CardEntry.ForInstance(card));

            if (Settings.ShowActionCards)
            {
                var actions = _definitions
                    .Select(d => (Definition: d, Match: query.MatchAction(d.SearchableText)))
                    .Where(pair => pair.Match is not null)
                    .Select(pair => CardEntry.ForDefinition(pair.Definition, pair.Match))
                    .ToList();
                actions.Sort((a, b) => b.Score.CompareTo(a.Score));
                // 有历史时动作排后面（历史更常用），只有动作命中搜索时才顶到最前
                if (entries.Count == 0) entries.InsertRange(0, actions);
                else entries.AddRange(actions);
            }
        }

        return entries;
    }

    private static bool MatchesFilter(ClipItem item, PanelFilter filter)
    {
        return filter switch
        {
            PanelFilter.All => true,
            PanelFilter.Text => item.Kind == ClipKind.Text && !item.Snippet,
            PanelFilter.Link => item.Kind == ClipKind.Link,
            PanelFilter.RichText => item.Kind == ClipKind.RichText,
            PanelFilter.Color => item.Kind == ClipKind.Color,
            PanelFilter.Image => item.Kind == ClipKind.Image,
            PanelFilter.File => item.Kind == ClipKind.File,
            PanelFilter.Pinned => item.IsPinned,
            PanelFilter.Snippets => item.Snippet,
            _ => true
        };
    }

    public int CountFor(PanelFilter filter) => filter switch
    {
        PanelFilter.All => _items.Count,
        PanelFilter.Pinned => _items.Count(i => i.IsPinned),
        PanelFilter.Snippets => _items.Count(i => i.Snippet),
        _ => _items.Count(i => MatchesFilter(i, filter))
    };

    public ClipItem? Find(Guid id) => _items.FirstOrDefault(i => i.Id == id);

    // MARK: - 卡片操作

    public void Delete(Guid id)
    {
        var item = Find(id);
        if (item is null) return;
        _items.Remove(item);
        Attachments.Delete(item.ImageFileName);
        Attachments.Delete(item.PdfFileName);
        _stack.Remove(id);
        RaiseChanged();
    }

    public void TogglePin(Guid id)
    {
        var item = Find(id);
        if (item is null) return;
        item.IsPinned = !item.IsPinned;
        RaiseChanged();
    }

    public void ToggleSnippet(Guid id)
    {
        var item = Find(id);
        if (item is null || item.Kind is not (ClipKind.Text or ClipKind.RichText)) return;
        item.IsSnippet = !item.Snippet;
        if (!item.Snippet) item.IsSnippet = null;
        RaiseChanged();
    }

    public ClipCategory EnsureCategory(string name)
    {
        var existing = _categories.FirstOrDefault(c => c.Name == name);
        if (existing is not null) return existing;
        var category = new ClipCategory
        {
            Name = name,
            ColorHex = ClipCategory.ColorHexFor(_categories.Count)
        };
        _categories.Add(category);
        return category;
    }

    public void AddCategory(string name)
    {
        if (string.IsNullOrWhiteSpace(name)) return;
        EnsureCategory(name.Trim());
        RaiseChanged();
    }

    public void RenameCategory(string id, string name)
    {
        var category = _categories.FirstOrDefault(c => c.Id == id);
        if (category is null || string.IsNullOrWhiteSpace(name)) return;
        category.Name = name.Trim();
        RaiseChanged();
    }

    public void DeleteCategory(string id)
    {
        _categories.RemoveAll(c => c.Id == id);
        foreach (var item in _items)
        {
            if (item.CategoryIds is null) continue;
            item.CategoryIds.RemoveAll(cid => cid == id);
            if (item.CategoryIds.Count == 0) item.CategoryIds = null;
        }
        RaiseChanged();
    }

    public void AssignCategory(Guid clipId, string categoryId)
    {
        var item = Find(clipId);
        if (item is null) return;
        var ids = item.CategoryList;
        if (ids.Contains(categoryId)) ids.Remove(categoryId); else ids.Add(categoryId);
        item.CategoryIds = ids.Count == 0 ? null : ids;
        if (item.CategoryIds is not null) item.IsPinned = true;
        RaiseChanged();
    }

    // MARK: - 粘贴

    /// <summary>
    /// 把一张卡片写进剪贴板并粘贴。片段展开、纯文本、Secret 都在这里统一处理。
    /// </summary>
    public bool Paste(ClipItem item, string? targetApp = null, bool forcePlainText = false)
    {
        if (item.Secret) return false;

        var plain = forcePlainText || Settings.PastePlainTextByDefault || RequiresPlainText(targetApp);
        var text = item.Snippet ? item.ExpandedSnippetText(_clipboard.Read().Text) : null;

        if (text is not null)
        {
            _clipboard.WriteText(text);
        }
        else if (plain)
        {
            _clipboard.WriteText(PlainTextOf(item));
        }
        else
        {
            _clipboard.Write(item);
        }

        item.MarkUsed();
        _paster.PasteIntoForeground();
        RaiseChanged();
        return true;
    }

    public bool RequiresPlainText(string? targetApp) =>
        _rules.Any(r => r.Kind == RuleKinds.PlainTextPaste && r.Matches(targetApp));

    public static string PlainTextOf(ClipItem item)
    {
        var raw = item.Text ?? item.Body;
        return TextTransform.ApplyAll(raw, new[] { "stripHTML", "collapseWhitespace", "trim" });
    }

    /// <summary>只复制不粘贴。</summary>
    public void Copy(ClipItem item, bool forcePlainText = false)
    {
        if (item.Secret) return;
        var plain = forcePlainText || Settings.PastePlainTextByDefault;
        if (item.Snippet) _clipboard.WriteText(item.ExpandedSnippetText(_clipboard.Read().Text));
        else if (plain) _clipboard.WriteText(PlainTextOf(item));
        else _clipboard.Write(item);
    }

    // MARK: - 动作

    public bool Execute(ActionDefinition definition, ActionValue? value)
    {
        var module = _modules.GetValueOrDefault(definition.Id);
        if (module is null) return false;
        var normalized = definition.Parameter?.Normalize(value) ?? value ?? ActionValue.OfToggle(true);
        var context = new SimpleActionContext(Settings, _ => { });
        var ok = module.Execute(definition, normalized, context);
        if (!ok) return false;

        _actionCards.Insert(0, new ActionCard
        {
            ActionId = definition.Id,
            Title = definition.Title,
            Value = normalized,
            CreatedAt = DateTimeOffset.Now,
            UseCount = 1
        });
        _actionCards = _actionCards.Take(60).ToList();
        RaiseChanged();
        return true;
    }

    public bool Execute(ActionCard card)
    {
        var definition = _definitions.FirstOrDefault(d => d.Id == card.ActionId);
        if (definition is null) return false;
        card.UseCount = (card.UseCount ?? 1) + 1;
        return Execute(definition, card.Value);
    }

    /// <summary>只落盘规则，设置页开关即时生效时用。</summary>
    public void SaveRulesOnly() => _storage.SaveRules(_rules);

    public ActionValue? ReadActionState(ActionDefinition definition) =>
        _modules.GetValueOrDefault(definition.Id)?.ReadState(definition);

    /// <summary>只执行、不记卡片。场景卡组合子动作时用。</summary>
    public bool RunActionById(string actionId, ActionValue value)
    {
        var definition = _definitions.FirstOrDefault(d => d.Id == actionId);
        var module = _modules.GetValueOrDefault(actionId);
        if (definition is null || module is null) return false;
        var normalized = definition.Parameter?.Normalize(value) ?? value;
        return module.Execute(definition, normalized, new SimpleActionContext(Settings, _ => { }));
    }

    // MARK: - 队列

    public StackPushResult PushToStack(Guid id)
    {
        var result = _stack.Push(id);
        RaiseChanged();
        return result;
    }

    public void RemoveFromStack(Guid id)
    {
        _stack.Remove(id);
        RaiseChanged();
    }

    public void MoveInStack(Guid id, int targetIndex)
    {
        _stack.Move(id, targetIndex);
        RaiseChanged();
    }

    /// <summary>依次粘贴整个队列；中途失败的位置会放回队首。</summary>
    public int PasteAllStack(Action<Guid>? beforeEach = null)
    {
        var count = 0;
        while (!_stack.IsEmpty)
        {
            var id = _stack.Take();
            if (id is null) break;
            var item = Find(id.Value);
            if (item is null) continue;
            beforeEach?.Invoke(item.Id);
            if (!Paste(item)) { _stack.Move(id.Value, 0); break; }
            count++;
        }
        RaiseChanged();
        return count;
    }

    public UsageStats Statistics() => UsageStats.Compute(_items, _actionCards);

    private void RaiseChanged() => Changed?.Invoke();

    private sealed class SimpleActionContext : IActionContext
    {
        public SimpleActionContext(AppSettings settings, Action<string> notify)
        {
            Settings = settings;
            NotifyAction = notify;
        }
        public AppSettings Settings { get; }
        private Action<string> NotifyAction { get; }
        public void Notify(string message) => NotifyAction(message);
    }
}
