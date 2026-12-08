using System;
using System.Linq;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using PasteLite.Core;

namespace PasteLite.App.Views;

public partial class StackWindow : Window
{
    private readonly HistoryService _service;
    private readonly Action _onChanged;

    public StackWindow(HistoryService service, Action onChanged)
    {
        InitializeComponent();
        _service = service;
        _onChanged = onChanged;
        _service.Changed += Rebuild;
        Closed += (_, _) => _service.Changed -= Rebuild;

        ClearButton.Click += (_, _) =>
        {
            _service.Stack.Clear();
            Persist();
        };
        PasteOneButton.Click += (_, _) =>
        {
            if (_service.PasteAllStack() > 0) { /* 只粘一张 */ }
        };
        PasteAllButton.Click += (_, _) =>
        {
            _service.PasteAllStack();
            Persist();
        };
        Rebuild();
    }

    private void Persist()
    {
        _onChanged();
        Rebuild();
    }

    private void Rebuild()
    {
        EntryPanel.Children.Clear();
        var entries = _service.Stack.Entries.ToList();
        CountText.Text = entries.Count == 0 ? "空" : $"{entries.Count} / {_service.Stack.Capacity}";
        if (entries.Count == 0)
        {
            EntryPanel.Children.Add(new TextBlock
            {
                Text = "队列是空的。在面板里按 Ctrl+S 把选中的卡片加入队列。",
                FontSize = 12,
                Foreground = Brushes.Gray,
                Margin = new Thickness(12)
            });
            return;
        }

        for (var index = 0; index < entries.Count; index++)
        {
            var entry = entries[index];
            var item = _service.Find(entry.ClipId);
            if (item is null) continue;

            var row = new Grid
            {
                ColumnDefinitions = new ColumnDefinitions("Auto,*,Auto,Auto,Auto"),
                Margin = new Thickness(8, 6)
            };
            var number = new TextBlock
            {
                Text = $"{index + 1}",
                Width = 22,
                FontSize = 11,
                Foreground = Brushes.Gray,
                VerticalAlignment = VerticalAlignment.Center
            };
            var body = new TextBlock
            {
                Text = item.Secret ? "••••••••" : item.PreviewLine(60),
                FontSize = 12.5,
                TextTrimming = TextTrimming.CharacterEllipsis,
                VerticalAlignment = VerticalAlignment.Center
            };
            var up = new Button { Content = "↑", Classes = { "ghost" }, Tag = entry.ClipId, IsEnabled = index > 0 };
            var down = new Button { Content = "↓", Classes = { "ghost" }, Tag = entry.ClipId, IsEnabled = index < entries.Count - 1 };
            var remove = new Button { Content = "✕", Classes = { "ghost" }, Tag = entry.ClipId };

            up.Click += (_, _) => { _service.Stack.MoveUp(entry.ClipId); Persist(); };
            down.Click += (_, _) => { _service.Stack.MoveDown(entry.ClipId); Persist(); };
            remove.Click += (_, _) => { _service.RemoveFromStack(entry.ClipId); Persist(); };

            Grid.SetColumn(body, 1);
            Grid.SetColumn(up, 2);
            Grid.SetColumn(down, 3);
            Grid.SetColumn(remove, 4);
            row.Children.Add(number);
            row.Children.Add(body);
            row.Children.Add(up);
            row.Children.Add(down);
            row.Children.Add(remove);
            EntryPanel.Children.Add(row);
        }
    }
}
