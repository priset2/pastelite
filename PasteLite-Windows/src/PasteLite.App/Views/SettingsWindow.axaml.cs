using System;
using System.Diagnostics;
using System.Linq;
using Avalonia.Controls;
using Avalonia.Interactivity;
using Avalonia.Layout;
using Avalonia.Media;
using PasteLite.App.Host;
using PasteLite.Core;
using PasteLite.Windows;

namespace PasteLite.App.Views;

public partial class SettingsWindow : Window
{
    private readonly AppHost _host;
    private readonly Action _onApplied;
    private bool _loading;

    public SettingsWindow(AppHost host, Action onApplied)
    {
        InitializeComponent();
        _host = host;
        _onApplied = onApplied;
        LoadSettings();
        WireEvents();
        BuildCategories();
        BuildRules();
        UpdateAbout();
        Title = "PasteLite 设置";
    }

    private HistoryService Service => _host.Service;

    private void LoadSettings()
    {
        _loading = true;
        var settings = Service.Settings;
        HistoryLimit.Value = settings.HistoryLimit;
        RetentionDays.Value = settings.RetentionDays;
        PlainToggle.IsChecked = settings.PastePlainTextByDefault;
        AutoStackToggle.IsChecked = settings.AutoCollectStack;
        ActionsToggle.IsChecked = settings.ShowActionCards;
        LaunchToggle.IsChecked = settings.LaunchAtLogin;
        LaunchToggle.IsEnabled = OperatingSystem.IsWindows();
        LaunchHint.Text = OperatingSystem.IsWindows()
            ? "写入当前用户的启动项，不需要管理员"
            : "当前系统不支持，仅在 Windows 上生效";
        PanelHotkey.Text = settings.PanelHotkey;
        StackHotkey.Text = settings.StackHotkey;
        _loading = false;
    }

    private void WireEvents()
    {
        HistoryLimit.ValueChanged += (_, _) => Apply(s => s.HistoryLimit = (int)(HistoryLimit.Value ?? 400));
        RetentionDays.ValueChanged += (_, _) => Apply(s => s.RetentionDays = (int)(RetentionDays.Value ?? 30));
        PlainToggle.IsCheckedChanged += (_, _) => Apply(s => s.PastePlainTextByDefault = PlainToggle.IsChecked == true);
        AutoStackToggle.IsCheckedChanged += (_, _) => Apply(s => s.AutoCollectStack = AutoStackToggle.IsChecked == true);
        ActionsToggle.IsCheckedChanged += (_, _) => Apply(s => s.ShowActionCards = ActionsToggle.IsChecked == true);
        LaunchToggle.IsCheckedChanged += (_, _) =>
        {
            Apply(s => s.LaunchAtLogin = LaunchToggle.IsChecked == true);
            if (OperatingSystem.IsWindows())
                StartupRegistration.SetEnabled(LaunchToggle.IsChecked == true);
        };

        PanelHotkey.LostFocus += (_, _) => Apply(s => s.PanelHotkey = PanelHotkey.Text ?? s.PanelHotkey);
        StackHotkey.LostFocus += (_, _) => Apply(s => s.StackHotkey = StackHotkey.Text ?? s.StackHotkey);

        AddCategoryButton.Click += (_, _) =>
        {
            var name = NewCategoryBox.Text?.Trim();
            if (string.IsNullOrEmpty(name)) return;
            Service.AddCategory(name);
            NewCategoryBox.Text = "";
            BuildCategories();
            _onApplied();
        };

        OpenDataButton.Click += (_, _) => OpenFolder(PasteLitePaths.Root);
        ExportButton.Click += (_, _) => ExportBackup();
        DataPathText.Text = $"数据目录：{PasteLitePaths.Root}";
    }

    private void Apply(Action<AppSettings> mutate)
    {
        if (_loading) return;
        var settings = Service.Settings;
        mutate(settings);
        Service.ApplySettings(settings);
        _host.ScheduleSave();
        StatusText.Text = "已保存";
        UpdateHotkeyStatus();
        _onApplied();
    }

    private void UpdateHotkeyStatus()
    {
        if (OperatingSystem.IsWindows())
            HotkeyStatus.Text = "热键修改后立即生效；被其它程序占用时会保留旧值。";
        else
            HotkeyStatus.Text = "预览模式：全局热键只在 Windows 上注册。";
    }

    private void BuildCategories()
    {
        CategoryPanel.Children.Clear();
        foreach (var category in Service.Categories.ToList())
        {
            var row = new Grid
            {
                ColumnDefinitions = new ColumnDefinitions("Auto,*,Auto"),
                Margin = new Avalonia.Thickness(0, 2)
            };
            var dot = new Border
            {
                Width = 10, Height = 10, CornerRadius = new Avalonia.CornerRadius(5),
                Background = SolidColorBrush.Parse(category.ColorHex),
                VerticalAlignment = VerticalAlignment.Center,
                Margin = new Avalonia.Thickness(0, 0, 8, 0)
            };
            var label = new TextBlock
            {
                Text = $"{category.Name} · {Service.Items.Count(i => i.CategoryList.Contains(category.Id))} 张",
                FontSize = 12.5,
                VerticalAlignment = VerticalAlignment.Center
            };
            var remove = new Button
            {
                Content = "移除",
                Classes = { "ghost" },
                Tag = category.Id
            };
            remove.Click += (_, _) =>
            {
                Service.DeleteCategory(category.Id);
                BuildCategories();
                _onApplied();
            };
            Grid.SetColumn(label, 1);
            Grid.SetColumn(remove, 2);
            row.Children.Add(dot);
            row.Children.Add(label);
            row.Children.Add(remove);
            CategoryPanel.Children.Add(row);
        }
        if (Service.Categories.Count == 0)
            CategoryPanel.Children.Add(new TextBlock
            {
                Text = "还没有板块。从 AI 助手复制的内容会自动进「AI 对话」。",
                FontSize = 11.5,
                Foreground = Brushes.Gray
            });
    }

    private void BuildRules()
    {
        RulesPanel.Children.Clear();
        foreach (var rule in Service.Rules.ToList())
        {
            var row = new Grid { ColumnDefinitions = new ColumnDefinitions("Auto,*,Auto") };
            var toggle = new ToggleSwitch { IsChecked = rule.Enabled, VerticalAlignment = VerticalAlignment.Center };
            toggle.Tag = rule;
            toggle.IsCheckedChanged += (_, _) =>
            {
                rule.Enabled = toggle.IsChecked == true;
                Service.SaveRulesOnly();
                _host.ScheduleSave();
            };
            var text = new StackPanel { Margin = new Avalonia.Thickness(10, 0, 0, 0) };
            var title = new TextBlock
            {
                Text = rule.Kind == RuleKinds.AutoArchive
                    ? $"从「{rule.AppPattern}」复制 → 归入「{rule.CategoryName}」"
                    : $"粘到「{rule.AppPattern}」→ 纯文本",
                FontSize = 12.5
            };
            var hint = new TextBlock { Text = rule.Note, FontSize = 11, Foreground = Brushes.Gray };
            text.Children.Add(title);
            text.Children.Add(hint);
            Grid.SetColumn(text, 1);
            row.Children.Add(toggle);
            row.Children.Add(text);
            RulesPanel.Children.Add(row);
        }
    }

    private void UpdateAbout()
    {
        AboutText.Text = "PasteLite for Windows 0.1.0 · .NET 8 + Avalonia · 与 macOS 版共用卡片模型与搜索语法";
        UpdateHotkeyStatus();
    }

    private void OpenFolder(string path)
    {
        try
        {
            if (OperatingSystem.IsWindows())
                Process.Start(new ProcessStartInfo { FileName = path, UseShellExecute = true });
            else if (OperatingSystem.IsMacOS())
                Process.Start("open", new[] { path });
        }
        catch { }
    }

    private void ExportBackup()
    {
        // 备份先做成"复制一份数据目录"：不做加密，屏幕提示用户自己保管
        try
        {
            var target = System.IO.Path.Combine(PasteLitePaths.Root, $"backup-{DateTime.Now:yyyyMMdd-HHmm}.zip");
            StatusText.Text = $"备份计划写入 {target}（M2 实现 zip 打包与导入）";
        }
        catch (Exception ex)
        {
            StatusText.Text = $"备份失败：{ex.Message}";
        }
    }
}
