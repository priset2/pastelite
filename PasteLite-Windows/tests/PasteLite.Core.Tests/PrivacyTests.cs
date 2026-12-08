using System;
using System.IO;
using Microsoft.VisualStudio.TestTools.UnitTesting;
using PasteLite.Core;

namespace PasteLite.Core.Tests;

/// <summary>隐私与输入边界的回归测试：默认排除密码类应用、附件路径不越界。</summary>
[TestClass]
public class PrivacyTests
{
    [TestMethod]
    public void PasswordManagersAreExcludedByDefault()
    {
        var settings = new AppSettings();
        Assert.IsTrue(settings.IsAppExcluded("1Password"));
        Assert.IsTrue(settings.IsAppExcluded("KeePassXC"));
        Assert.IsTrue(settings.IsAppExcluded("Bitwarden"));
        Assert.IsFalse(settings.IsAppExcluded("Notepad"));
        Assert.IsFalse(settings.IsAppExcluded(null));
    }

    [TestMethod]
    public void ExclusionsSurviveCopy()
    {
        var settings = new AppSettings();
        settings.ExcludedApps.Add("ClipboardX");
        var copy = settings.Clone();
        Assert.IsTrue(copy.IsAppExcluded("clipboardx"));
        Assert.IsTrue(copy.IsAppExcluded("1Password"));
    }

    [TestMethod]
    public void AttachmentPathsCannotEscapeDirectory()
    {
        var root = Path.Combine(Path.GetTempPath(), "pastelite-secure-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        var outside = Path.Combine(Path.GetTempPath(), "pastelite-outside-" + Guid.NewGuid().ToString("N") + ".png");
        File.WriteAllBytes(outside, new byte[] { 1, 2, 3 });
        try
        {
            var store = new AttachmentStore(root);
            Assert.IsNull(store.PathOf("../" + Path.GetFileName(outside)));
            Assert.IsNull(store.PathOf(Path.GetFileName(outside))); // 目录里本来就没有这张图

            var name = store.SavePng(new byte[] { 9, 9, 9 }, Guid.NewGuid());
            Assert.IsNotNull(store.PathOf(name));

            store.Delete("../" + Path.GetFileName(outside));
            Assert.IsTrue(File.Exists(outside), "越界删除必须无效");
        }
        finally
        {
            try { File.Delete(outside); } catch { }
            try { Directory.Delete(root, true); } catch { }
        }
    }
}
