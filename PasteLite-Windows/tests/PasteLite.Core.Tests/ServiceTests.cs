using System;
using System.Collections.Generic;
using System.Linq;
using Microsoft.VisualStudio.TestTools.UnitTesting;
using PasteLite.Core;

namespace PasteLite.Tests;

internal sealed class MemoryStorage : IHistoryStorage
{
    public List<ClipItem> Items = new();
    public List<ActionCard> Actions = new();
    public List<ClipCategory> Categories = new();
    public List<AutomationRule> Rules = new();
    public List<StackEntry> Stack = new();
    public AppSettings Settings = new();

    public List<ClipItem> LoadItems() => Items.Select(i => i.Clone()).ToList();
    public void SaveItems(IReadOnlyList<ClipItem> items) => Items = items.Select(i => i.Clone()).ToList();
    public List<ActionCard> LoadActions() => Actions.ToList();
    public void SaveActions(IReadOnlyList<ActionCard> actions) => Actions = actions.ToList();
    public List<ClipCategory> LoadCategories() => Categories.ToList();
    public void SaveCategories(IReadOnlyList<ClipCategory> categories) => Categories = categories.ToList();
    public List<AutomationRule> LoadRules() => Rules.ToList();
    public void SaveRules(IReadOnlyList<AutomationRule> rules) => Rules = rules.ToList();
    public List<StackEntry> LoadStack() => Stack.ToList();
    public void SaveStack(IReadOnlyList<StackEntry> entries) => Stack = entries.ToList();
    public AppSettings LoadSettings() => Settings.Clone();
    public void SaveSettings(AppSettings settings) => Settings = settings.Clone();
}

internal sealed class FakeClipboard : IClipboardService
{
    public ClipboardPayload Payload = new();
    public ClipItem? Written;
    public string? WrittenText;
    public event EventHandler<ClipboardPayload>? Changed;

    public ClipboardPayload Read() => Payload;
    public void Write(ClipItem item, bool plainTextOnly = false)
    {
        Written = item;
        if (plainTextOnly) WrittenText = item.Text;
    }
    public void WriteText(string text) => WrittenText = text;
    public void Emit(ClipboardPayload payload) => Changed?.Invoke(this, payload);
}

internal sealed class FakePaster : IPaster
{
    public int Count { get; private set; }
    public bool PasteIntoForeground()
    {
        Count++;
        return true;
    }
}

internal sealed class PlainSecretProtector : ISecretProtector
{
    public byte[] Protect(byte[] plain) => plain;
    public byte[]? Unprotect(byte[] cipher) => cipher;
}

internal sealed class FakeModule : IActionModule
{
    public List<string> Executed = new();
    public IEnumerable<ActionDefinition> Definitions { get; } = new List<ActionDefinition>
    {
        new("test.volume", "系统音量", "\uE767", "声音", new[] { "volume" }, ActionParameter.Number("音量", "%", 0, 100))
    };

    public ActionValue? ReadState(ActionDefinition definition) => ActionValue.OfNumber(50);

    public bool Execute(ActionDefinition definition, ActionValue value, IActionContext context)
    {
        Executed.Add($"{definition.Id}:{value.Number}");
        return true;
    }
}

[TestClass]
public class HistoryServiceTests
{
    private static (HistoryService Service, MemoryStorage Storage, FakeClipboard Clipboard, FakePaster Paster)
        Create()
    {
        var storage = new MemoryStorage();
        var clipboard = new FakeClipboard();
        var paster = new FakePaster();
        var service = new HistoryService(storage, clipboard, paster, new PlainSecretProtector(),
            new AttachmentStore(System.IO.Path.Combine(System.IO.Path.GetTempPath(), "pastelite-tests-" + Guid.NewGuid())));
        service.Load();
        return (service, storage, clipboard, paster);
    }

    [TestMethod]
    public void CaptureStoresAndDeduplicates()
    {
        var (service, _, _, _) = Create();
        service.Capture(new ClipboardPayload { Text = "hello" });
        service.Capture(new ClipboardPayload { Text = "world" });
        service.Capture(new ClipboardPayload { Text = "hello" });
        Assert.AreEqual(2, service.Items.Count);
        Assert.AreEqual("hello", service.Items[0].Text);
    }

    [TestMethod]
    public void CaptureSkipsExcludedApp()
    {
        var (service, _, _, _) = Create();
        service.Settings.ExcludedApps.Add("KeePass");
        Assert.IsNull(service.Capture(new ClipboardPayload { Text = "x", SourceName = "KeePassXC" }));
        Assert.AreEqual(0, service.Items.Count);
    }

    [TestMethod]
    public void AiCopiesAreAutoArchivedAndPinned()
    {
        var (service, _, _, _) = Create();
        service.Capture(new ClipboardPayload { Text = "提示词", SourceName = "Doubao" });
        var item = service.Items[0];
        Assert.IsTrue(item.IsPinned);
        Assert.AreEqual(1, item.CategoryList.Count);
        Assert.AreEqual("AI 对话", service.Categories.Single().Name);
    }

    [TestMethod]
    public void AutoCollectStackPushesNewItems()
    {
        var (service, _, _, _) = Create();
        service.Settings.AutoCollectStack = true;
        var item = service.Capture(new ClipboardPayload { Text = "one" })!;
        Assert.IsTrue(service.Stack.Contains(item.Id));
    }

    [TestMethod]
    public void QueryFiltersAndSearches()
    {
        var (service, _, _, _) = Create();
        service.Capture(new ClipboardPayload { Text = "2026 发票" });
        service.Capture(new ClipboardPayload { Text = "https://example.com" });
        var links = service.Query("", PanelFilter.Link);
        Assert.AreEqual(1, links.Count);
        Assert.AreEqual(ClipKind.Link, links[0].Item!.Kind);
        var hits = service.Query("发票");
        Assert.IsTrue(hits.Any(entry => entry.Item?.Text == "2026 发票"));
    }

    [TestMethod]
    public void ActionDefinitionsAppearInAllView()
    {
        var (service, _, _, _) = Create();
        service.RegisterModule(new FakeModule());
        var entries = service.Query("");
        Assert.IsTrue(entries.Any(e => e.Kind == EntryKind.ActionDefinition && e.Definition!.Id == "test.volume"));
        var filtered = service.Query("kind:text");
        Assert.IsFalse(filtered.Any(e => e.Kind == EntryKind.ActionDefinition));
    }

    [TestMethod]
    public void ContentComesBeforeActionDefinitions()
    {
        var (service, _, _, _) = Create();
        service.RegisterModule(new FakeModule());
        service.Capture(new ClipboardPayload { Text = "just copied" });
        var entries = service.Query("");
        var firstContent = entries.FindIndex(e => e.Kind == EntryKind.Content);
        var firstAction = entries.FindIndex(e => e.Kind == EntryKind.ActionDefinition);
        Assert.IsTrue(firstContent >= 0 && firstAction > firstContent, "历史卡片应排在动作卡前面");
    }

    [TestMethod]
    public void PasteWritesAndMarksUsed()
    {
        var (service, _, clipboard, paster) = Create();
        var item = service.Capture(new ClipboardPayload { Text = "paste me" })!;
        Assert.IsTrue(service.Paste(item));
        Assert.AreEqual("paste me", clipboard.WrittenText ?? clipboard.Written?.Text);
        Assert.AreEqual(1, paster.Count);
        Assert.AreEqual(1, service.Find(item.Id)!.TimesUsed);
    }

    [TestMethod]
    public void PlainTextRuleAppliesForTerminal()
    {
        var (service, _, clipboard, _) = Create();
        var item = service.Capture(new ClipboardPayload { Text = "<b>hi</b>", Html = "<b>hi</b>" })!;
        service.Paste(item, targetApp: "WindowsTerminal");
        Assert.AreEqual("hi", clipboard.WrittenText);
    }

    [TestMethod]
    public void SnippetExpandsAtPasteTime()
    {
        var (service, _, clipboard, _) = Create();
        var item = service.Capture(new ClipboardPayload { Text = "今天是 {date}" })!;
        service.ToggleSnippet(item.Id);
        clipboard.Payload.Text = "clip";
        service.Paste(item);
        Assert.IsTrue(service.Find(item.Id)!.Snippet);
        Assert.IsFalse(clipboard.WrittenText!.Contains("{date"));
    }

    [TestMethod]
    public void CategoriesAssignAndDelete()
    {
        var (service, _, _, _) = Create();
        var item = service.Capture(new ClipboardPayload { Text = "x" })!;
        service.AddCategory("工作");
        var category = service.Categories.Single();
        service.AssignCategory(item.Id, category.Id);
        Assert.IsTrue(service.Find(item.Id)!.IsPinned);
        service.DeleteCategory(category.Id);
        Assert.AreEqual(0, service.Categories.Count);
        Assert.IsNull(service.Find(item.Id)!.CategoryIds);
    }

    [TestMethod]
    public void ExecuteRecordsActionCard()
    {
        var (service, _, _, _) = Create();
        var module = new FakeModule();
        service.RegisterModule(module);
        var definition = service.Definitions.Single(d => d.Id == "test.volume");
        Assert.IsTrue(service.Execute(definition, ActionValue.OfNumber(30)));
        Assert.AreEqual(1, service.ActionCards.Count);
        Assert.AreEqual("test.volume:30", module.Executed.Single());

        var card = service.ActionCards[0];
        Assert.IsTrue(service.Execute(card));
        Assert.AreEqual(2, card.UseCount);
    }

    [TestMethod]
    public void StackPasteAllStopsWhenEmpty()
    {
        var (service, _, _, _) = Create();
        var a = service.Capture(new ClipboardPayload { Text = "a" })!;
        var b = service.Capture(new ClipboardPayload { Text = "b" })!;
        service.PushToStack(a.Id);
        service.PushToStack(b.Id);
        var pasted = service.PasteAllStack();
        Assert.AreEqual(2, pasted);
        Assert.IsTrue(service.Stack.IsEmpty);
    }

    [TestMethod]
    public void DeleteRemovesFromStack()
    {
        var (service, _, _, _) = Create();
        var item = service.Capture(new ClipboardPayload { Text = "z" })!;
        service.PushToStack(item.Id);
        service.Delete(item.Id);
        Assert.AreEqual(0, service.Items.Count);
        Assert.IsFalse(service.Stack.Contains(item.Id));
    }

    [TestMethod]
    public void SaveAndReloadKeepsData()
    {
        var (service, storage, _, _) = Create();
        service.Capture(new ClipboardPayload { Text = "持久化" });
        service.Save();
        var reloaded = new HistoryService(storage, new FakeClipboard(), new FakePaster(),
            new PlainSecretProtector(), service.Attachments);
        reloaded.Load();
        Assert.AreEqual(1, reloaded.Items.Count);
        Assert.AreEqual("持久化", reloaded.Items[0].Text);
    }

    [TestMethod]
    public void StatisticsCountKinds()
    {
        var (service, _, _, _) = Create();
        service.Capture(new ClipboardPayload { Text = "a" });
        service.Capture(new ClipboardPayload { Text = "https://a.com" });
        var stats = service.Statistics();
        Assert.AreEqual(2, stats.Total);
        Assert.AreEqual(1, stats.ByKind[ClipKind.Link]);
        Assert.AreEqual(1, stats.ByKind[ClipKind.Text]);
    }
}
