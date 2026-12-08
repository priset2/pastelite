using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text;
using System.Text.Json;
using System.Threading.Tasks;
using Microsoft.VisualStudio.TestTools.UnitTesting;
using PasteLite.Core;

namespace PasteLite.Tests;

[TestClass]
public class ClipItemTests
{
    private static ClipItem Text(string value) => new() { Kind = ClipKind.Text, Text = value };

    [TestMethod]
    public void FingerprintSeparatesKinds()
    {
        var text = Text("hello");
        var link = new ClipItem { Kind = ClipKind.Link, UrlString = "hello" };
        Assert.AreNotEqual(text.Fingerprint, link.Fingerprint);
        Assert.AreEqual(text.Fingerprint, Text("hello").Fingerprint);
    }

    [TestMethod]
    public void HasSameContentIgnoresSourceAndTime()
    {
        var a = Text("同样的内容");
        var b = Text("同样的内容");
        b.SourceName = "Doubao";
        b.CreatedAt = a.CreatedAt.AddHours(3);
        Assert.IsTrue(a.HasSameContent(b));
        Assert.IsFalse(a.HasSameContent(Text("不同的内容")));
    }

    [TestMethod]
    public void SecretCardMasksBodyAndSearchIndex()
    {
        var item = Text("我的密码是 123456");
        item.IsSecret = true;
        Assert.AreEqual("••••••••", item.DisplayBody);
        Assert.IsFalse(item.SearchableText.Contains("123456"));
    }

    [TestMethod]
    public void FileCardHeadlineAndBody()
    {
        var item = new ClipItem { Kind = ClipKind.File, FilePaths = new List<string> { @"/tmp/a.png" } };
        Assert.AreEqual("1 个文件", item.Headline);
        Assert.AreEqual("a.png", item.Body);
        var two = new ClipItem { Kind = ClipKind.File, FilePaths = new List<string> { "a", "b" } };
        Assert.AreEqual("2 个文件", two.Headline);
        Assert.AreEqual("a\nb", two.Body);
    }

    [TestMethod]
    public void MarkUsedIncrementsCount()
    {
        var item = Text("x");
        item.MarkUsed();
        item.MarkUsed();
        Assert.AreEqual(2, item.TimesUsed);
        Assert.IsNotNull(item.LastUsedAt);
    }
}

[TestClass]
public class HistoryPolicyTests
{
    [TestMethod]
    public void InsertPutsNewestFirstAndDeduplicates()
    {
        var policy = new HistoryPolicy(limit: 3);
        var items = new List<ClipItem>();
        items = policy.Insert(ClipItem.NewText("a"), items);
        items = policy.Insert(ClipItem.NewText("b"), items);
        Assert.AreEqual("b", items[0].Text);
        items = policy.Insert(ClipItem.NewText("a"), items);
        Assert.AreEqual("a", items[0].Text);
        Assert.AreEqual(2, items.Count);
    }

    [TestMethod]
    public void TrimKeepsPinnedItems()
    {
        var policy = new HistoryPolicy(limit: 2);
        var pinned = ClipItem.NewText("pin");
        pinned.IsPinned = true;
        var items = new List<ClipItem> { pinned, ClipItem.NewText("b"), ClipItem.NewText("c") };
        var trimmed = policy.Trim(items);
        Assert.AreEqual(2, trimmed.Count);
        Assert.IsTrue(trimmed[0].IsPinned);
    }

    [TestMethod]
    public void RetentionDropsOldNonPinned()
    {
        var policy = new HistoryPolicy(limit: 100, retentionDays: 7);
        var now = DateTimeOffset.Now;
        var old = new ClipItem { Kind = ClipKind.Text, Text = "old", CreatedAt = now.AddDays(-30) };
        var pinnedOld = new ClipItem { Kind = ClipKind.Text, Text = "pinned", CreatedAt = now.AddDays(-30), IsPinned = true };
        var fresh = new ClipItem { Kind = ClipKind.Text, Text = "new", CreatedAt = now };
        var result = policy.Trim(new List<ClipItem> { fresh, old, pinnedOld }, now);
        Assert.AreEqual(2, result.Count);
        Assert.IsTrue(result.Any(x => x.Text == "pinned"));
    }

    [TestMethod]
    public void MergeKeepsUserOrganisation()
    {
        var existing = ClipItem.NewText("same");
        existing.IsPinned = true;
        existing.CategoryIds = new List<string> { "cat1" };
        existing.IsSecret = true;
        var incoming = ClipItem.NewText("same");
        incoming.CategoryIds = new List<string> { "cat2" };
        var merged = HistoryPolicy.Merge(existing, incoming);
        Assert.IsTrue(merged.IsPinned);
        Assert.IsTrue(merged.Secret);
        CollectionAssert.AreEquivalent(new[] { "cat1", "cat2" }, merged.CategoryList);
        Assert.AreEqual(incoming.Id, merged.Id);
    }
}

[TestClass]
public class SearchQueryTests
{
    [TestMethod]
    public void ParsesOperators()
    {
        var query = ClipSearchQuery.Parse("kind:image app:豆包 before:2026-12-01 发票");
        Assert.IsTrue(query.Kinds.Contains(ClipKind.Image));
        Assert.AreEqual("豆包", query.AppNeedle);
        Assert.IsNotNull(query.Before);
        Assert.AreEqual("发票", query.Text);
        Assert.IsTrue(query.HasClipConstraint);
    }

    [TestMethod]
    public void UnknownOperatorFallsBackToText()
    {
        var query = ClipSearchQuery.Parse("weird:thing hello");
        Assert.AreEqual("weird:thing hello", query.Text);
    }

    [TestMethod]
    public void ChineseAliasesWork()
    {
        var query = ClipSearchQuery.Parse("应用:豆包 置顶:是 前:2026-01-01");
        Assert.AreEqual("豆包", query.AppNeedle);
        Assert.IsTrue(query.PinnedOnly);
        Assert.IsNotNull(query.Before);
    }

    [TestMethod]
    public void RelativeDatesResolve()
    {
        var now = new DateTimeOffset(2026, 12, 8, 10, 0, 0, TimeSpan.FromHours(8));
        Assert.IsNotNull(ClipSearchQuery.ParseDate("today", now, endOfDay: true));
        Assert.IsNotNull(ClipSearchQuery.ParseDate("3d", now, endOfDay: false));
        Assert.IsNull(ClipSearchQuery.ParseDate("notadate", now, endOfDay: false));
    }

    [TestMethod]
    public void MatchesEveryTerm()
    {
        var item = ClipItem.NewText("2026 年 12 月的发票");
        Assert.IsTrue(ClipSearchQuery.Parse("发票 2026").Matches(item));
        Assert.IsFalse(ClipSearchQuery.Parse("发票 2025").Matches(item));
    }

    [TestMethod]
    public void FiltersByKindAndPinned()
    {
        var image = new ClipItem { Kind = ClipKind.Image, ImageFileName = "a.png" };
        Assert.IsFalse(ClipSearchQuery.Parse("kind:text").Matches(image));
        Assert.IsTrue(ClipSearchQuery.Parse("kind:image").Matches(image));
        Assert.IsFalse(ClipSearchQuery.Parse("pinned:true").Matches(image));
        image.IsPinned = true;
        Assert.IsTrue(ClipSearchQuery.Parse("pinned:true").Matches(image));
    }

    [TestMethod]
    public void QuotedPhraseIsSingleTerm()
    {
        var tokens = ClipSearchQuery.Tokenize("hello \"two words\"").ToList();
        Assert.AreEqual(2, tokens.Count);
        Assert.AreEqual("\"two words\"", tokens[1]);
    }

    [TestMethod]
    public void ActionSearchRespectsConstraints()
    {
        var query = ClipSearchQuery.Parse("kind:text 音量");
        Assert.IsNull(query.MatchAction("音量"));
        Assert.IsNotNull(ClipSearchQuery.Parse("音量").MatchAction("系统音量"));
    }
}

[TestClass]
public class TextTransformTests
{
    [TestMethod]
    public void TrimAndCollapse()
    {
        Assert.AreEqual("a", TextTransform.ById("trim")!.Apply("  a \n"));
        Assert.AreEqual("a b\n\nc", TextTransform.ById("collapseWhitespace")!.Apply("a   b\n\n\n\nc"));
    }

    [TestMethod]
    public void StripHtmlUnescapes()
    {
        Assert.AreEqual(" hello & world", TextTransform.ById("stripHTML")!.Apply("<b> hello </b>&amp; world"));
    }

    [TestMethod]
    public void CaseStyles()
    {
        Assert.AreEqual("helloWorld", TextTransform.ById("camelCase")!.Apply("hello world"));
        Assert.AreEqual("hello_world", TextTransform.ById("snakeCase")!.Apply("hello world"));
        Assert.AreEqual("hello-world", TextTransform.ById("kebabCase")!.Apply("HelloWorld"));
        Assert.AreEqual("Http Server", TextTransform.ById("titleCase")!.Apply("HTTPServer"));
    }

    [TestMethod]
    public void JsonRoundTrip()
    {
        var pretty = TextTransform.ById("jsonPretty")!.Apply("{\"a\":1}");
        StringAssert.Contains(pretty, "\n");
        Assert.AreEqual("{\"a\":1}", TextTransform.ById("jsonMinify")!.Apply(pretty));
        Assert.AreEqual("not json", TextTransform.ById("jsonPretty")!.Apply("not json"));
    }

    [TestMethod]
    public void Encoding()
    {
        Assert.AreEqual("aGVsbG8=", TextTransform.ById("base64Encode")!.Apply("hello"));
        Assert.AreEqual("hello", TextTransform.ById("base64Decode")!.Apply("aGVsbG8="));
        Assert.AreEqual("hello%20world", TextTransform.ById("urlEncode")!.Apply("hello world"));
        Assert.AreEqual("hello world", TextTransform.ById("urlDecode")!.Apply("hello%20world"));
    }

    [TestMethod]
    public void HashIsStable()
    {
        Assert.AreEqual(
            "5d41402abc4b2a76b9719d911017c592",
            TextTransform.ById("md5")!.Apply("hello"));
        Assert.AreEqual(
            "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824",
            TextTransform.ById("sha256")!.Apply("hello"));
    }

    [TestMethod]
    public void CleanUrlDropsTracking()
    {
        var cleaned = TextTransform.ById("cleanURL")!.Apply("https://a.com/p?utm_source=x&id=1#top");
        Assert.AreEqual("https://a.com/p?id=1#top", cleaned);
    }

    [TestMethod]
    public void HalfWidth()
    {
        Assert.AreEqual("ABC 123", TextTransform.ById("toHalfWidth")!.Apply("ＡＢＣ　１２３"));
    }

    [TestMethod]
    public void Timestamp()
    {
        var converted = TextTransform.ById("timestampToDate")!.Apply("1700000000");
        Assert.AreEqual(19, converted.Length);
        StringAssert.Contains(converted, "-");
        Assert.AreEqual("abc", TextTransform.ById("timestampToDate")!.Apply("abc"));
    }

    [TestMethod]
    public void LineOps()
    {
        Assert.AreEqual("a\nb", TextTransform.ById("sortLines")!.Apply("b\na"));
        Assert.AreEqual("a\nb", TextTransform.ById("uniqueLines")!.Apply("a\na\nb"));
        Assert.AreEqual("a\nb", TextTransform.ById("removeEmptyLines")!.Apply("a\n\nb"));
        Assert.AreEqual("a b", TextTransform.ById("joinLines")!.Apply("a\nb"));
    }
}

[TestClass]
public class SnippetTests
{
    [TestMethod]
    public void DateVariables()
    {
        var now = new DateTimeOffset(2026, 12, 8, 14, 30, 0, TimeSpan.FromHours(8));
        Assert.AreEqual("2026-12-08", SnippetExpander.Expand("{date}", null, now: now));
        Assert.AreEqual("2026-12-15", SnippetExpander.Expand("{date+7}", null, now: now));
        Assert.AreEqual("14:30", SnippetExpander.Expand("{time}", null, now: now));
        Assert.AreEqual("星期二", SnippetExpander.Expand("{weekday}", null, now: now));
        Assert.AreEqual("2026/12/08", SnippetExpander.Expand("{date:yyyy/MM/dd}", null, now: now));
    }

    [TestMethod]
    public void ClipboardAndUnknown()
    {
        Assert.AreEqual("copied", SnippetExpander.Expand("{clipboard}", "copied"));
        Assert.AreEqual("{unknown}", SnippetExpander.Expand("{unknown}", null));
    }

    [TestMethod]
    public void AskFieldsAreCollectedOnce()
    {
        var template = "亲爱的{ask:称呼}，{ask:称呼}您好";
        CollectionAssert.AreEqual(new[] { "称呼" }, SnippetExpander.Fields(template));
        Assert.AreEqual("亲爱的小王，小王您好",
            SnippetExpander.Expand(template, null, new Dictionary<string, string> { ["称呼"] = "小王" }));
        Assert.AreEqual("亲爱的，您好", SnippetExpander.Expand(template, null));
    }

    [TestMethod]
    public void CursorOffset()
    {
        var (text, offset) = SnippetExpander.ExpandWithCursor("ab{cursor}cd", null);
        Assert.AreEqual("abcd", text);
        Assert.AreEqual(2, offset);
    }

    [TestMethod]
    public void UuidFormat()
    {
        var hex = SnippetExpander.Expand("{uuid:hex}", null);
        Assert.AreEqual(32, hex.Length);
        Assert.IsFalse(hex.Contains('-'));
    }
}

[TestClass]
public class StackTests
{
    [TestMethod]
    public void FifoAndUndo()
    {
        var stack = new PasteStack();
        var a = Guid.NewGuid();
        var b = Guid.NewGuid();
        Assert.AreEqual(StackPushResult.Added, stack.Push(a));
        Assert.AreEqual(StackPushResult.Duplicate, stack.Push(a));
        stack.Push(b);
        Assert.AreEqual(a, stack.Take());
        Assert.AreEqual(1, stack.Count);
        Assert.AreEqual(1, stack.PositionOf(b));
    }

    [TestMethod]
    public void CapacityIsEnforced()
    {
        var stack = new PasteStack(capacity: 2);
        stack.Push(Guid.NewGuid());
        stack.Push(Guid.NewGuid());
        Assert.AreEqual(StackPushResult.Full, stack.Push(Guid.NewGuid()));
    }

    [TestMethod]
    public void Reorder()
    {
        var stack = new PasteStack();
        var a = Guid.NewGuid();
        var b = Guid.NewGuid();
        var c = Guid.NewGuid();
        stack.Push(a); stack.Push(b); stack.Push(c);
        stack.MoveUp(c);
        Assert.AreEqual(2, stack.PositionOf(c));
        stack.Move(c, 0);
        Assert.AreEqual(1, stack.PositionOf(c));
        stack.MoveDown(c);
        Assert.AreEqual(2, stack.PositionOf(c));
    }

    [TestMethod]
    public void RetainAndRemap()
    {
        var stack = new PasteStack();
        var a = Guid.NewGuid();
        var b = Guid.NewGuid();
        stack.Push(a); stack.Push(b);
        stack.RetainExisting(new[] { b });
        Assert.IsFalse(stack.Contains(a));
        var c = Guid.NewGuid();
        stack.Remap(b, c);
        Assert.IsTrue(stack.Contains(c));
        Assert.IsFalse(stack.Contains(b));
    }
}

[TestClass]
public class FactoryTests
{
    [TestMethod]
    public void DetectKinds()
    {
        Assert.AreEqual(ClipKind.Text, ClipItemFactory.Create(new ClipboardPayload { Text = "hello" })!.Kind);
        Assert.AreEqual(ClipKind.Link,
            ClipItemFactory.Create(new ClipboardPayload { Text = "https://example.com/a" })!.Kind);
        Assert.AreEqual(ClipKind.Image,
            ClipItemFactory.Create(new ClipboardPayload { ImagePng = new byte[] { 1, 2 } })!.Kind);
        Assert.AreEqual(ClipKind.File,
            ClipItemFactory.Create(new ClipboardPayload { FilePaths = new List<string> { "a" } })!.Kind);
        Assert.AreEqual(ClipKind.RichText,
            ClipItemFactory.Create(new ClipboardPayload { Text = "x", Html = "<b>x</b>" })!.Kind);
    }

    [TestMethod]
    public void IgnoresEmptyAndConcealed()
    {
        Assert.IsNull(ClipItemFactory.Create(new ClipboardPayload()));
        Assert.IsNull(ClipItemFactory.Create(new ClipboardPayload { Text = "secret", ShouldIgnore = true }));
    }

    [TestMethod]
    public void SplitsUrlList()
    {
        var items = ClipItemFactory.SplitLinks("https://a.com\nhttps://b.com/path");
        Assert.AreEqual(2, items.Count);
        Assert.AreEqual(ClipKind.Link, items[0].Kind);
    }

    [TestMethod]
    public void PureUrlListDetection()
    {
        Assert.IsTrue(UrlMiner.IsPureUrlList("https://a.com\nhttps://b.com", out var urls));
        Assert.AreEqual(2, urls.Count);
        Assert.IsFalse(UrlMiner.IsPureUrlList("看这个 https://a.com 很好", out _));
    }
}

[TestClass]
public class JsonTests
{
    [TestMethod]
    public void RoundTripsItemWithCamelCase()
    {
        var item = new ClipItem { Kind = ClipKind.RichText, Text = "hi", IsPinned = true, IsSecret = true };
        var json = JsonCodec.Serialize(item);
        StringAssert.Contains(json, "\"kind\": \"richText\"");
        var back = JsonCodec.Parse<ClipItem>(json)!;
        Assert.AreEqual(ClipKind.RichText, back.Kind);
        Assert.AreEqual("hi", back.Text);
        Assert.IsTrue(back.IsPinned);
        Assert.IsTrue(back.Secret);
    }

    [TestMethod]
    public void RoundTripsActionValue()
    {
        var number = JsonCodec.Parse<ActionCard>(JsonCodec.Serialize(new ActionCard { Value = ActionValue.OfNumber(42) }))!;
        Assert.AreEqual(42, number.Value.Number);
        var toggle = JsonCodec.Parse<ActionCard>(JsonCodec.Serialize(new ActionCard { Value = ActionValue.OfToggle(true) }))!;
        Assert.IsTrue(toggle.Value.Toggle);
        var choice = JsonCodec.Parse<ActionCard>(JsonCodec.Serialize(new ActionCard { Value = ActionValue.OfChoice("1h") }))!;
        Assert.AreEqual("1h", choice.Value.Choice);
    }

    [TestMethod]
    public void ReadsMacLegacyNumber()
    {
        var card = JsonCodec.Parse<ActionCard>("{\"value\": 33.5}")!;
        Assert.AreEqual(33.5, card.Value.Number);
    }
}
