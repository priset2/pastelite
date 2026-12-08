using System;
using System.Linq;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Interactivity;
using Avalonia.Threading;
using PasteLite.App.ViewModels;
using PasteLite.Core;

namespace PasteLite.App.Views;

public partial class PanelWindow : Window
{
    private readonly PanelViewModel _viewModel;
    private readonly Action _openSettings;
    private readonly Action _openStack;
    private bool _suppressHide;
    /// <summary>Windows 上失焦即收起；开发预览时保持常驻，方便截图。</summary>
    public bool HideOnDeactivate = true;

    public PanelWindow(HistoryService service, string attachmentDirectory,
        Action openSettings, Action openStack)
    {
        InitializeComponent();
        _viewModel = new PanelViewModel(service, attachmentDirectory);
        _openSettings = openSettings;
        _openStack = openStack;
        DataContext = _viewModel;

        SearchBox.TextChanged += (_, _) => _viewModel.Search = SearchBox.Text ?? "";
        SettingsButton.Click += (_, _) => { WithSuppressedHide(_openSettings); };
        StackButton.Click += (_, _) => { WithSuppressedHide(_openStack); };
        PasteButton.Click += (_, _) => PasteSelected();
        Deactivated += OnDeactivated;

        AddHandler(KeyDownEvent, OnPreviewKeyDown, RoutingStrategies.Tunnel);
        Opened += (_, _) => Dispatcher.UIThread.Post(() => SearchBox.Focus());
    }

    private void WithSuppressedHide(Action action)
    {
        _suppressHide = true;
        try { action(); }
        finally { Dispatcher.UIThread.Post(() => _suppressHide = false); }
    }

    private void OnDeactivated(object? sender, EventArgs e)
    {
        if (_suppressHide || !HideOnDeactivate) return;
        Hide();
    }

    /// <summary>贴在工作区底部居中，跟随鼠标所在屏幕。</summary>
    public void ShowAtBottom()
    {
        var screen = Screens.ScreenFromWindow(this) ?? Screens.Primary;

        if (screen is not null)
        {
            var scale = screen.Scaling <= 0 ? 1.0 : screen.Scaling;
            var width = Math.Min(1120, screen.WorkingArea.Width / scale * 0.72);
            Width = width;
            var pixelWidth = (int)(width * scale);
            var x = screen.WorkingArea.X + (screen.WorkingArea.Width - pixelWidth) / 2;
            var pixelHeight = (int)(Height * scale);
            var y = screen.WorkingArea.Y + screen.WorkingArea.Height - pixelHeight - (int)(72 * scale);
            Position = new PixelPoint(x, y);
        }
        _viewModel.Refresh();
        Show();
        Activate();
        Dispatcher.UIThread.Post(() => SearchBox.Focus());
    }

    public void ResetSearch()
    {
        SearchBox.Text = "";
    }

    /// <summary>设置改完后刷新一次（历史条数、板块都可能变）。</summary>
    public void ReflectSettings()
    {
        _viewModel.Refresh();
    }

    private void PasteSelected(bool plainText = false)
    {
        if (_viewModel.SelectedCard is null) return;
        // 先收起面板把焦点还给原来的窗口，再发 Ctrl+V，否则按键会落进面板自己的搜索框
        Hide();
        _viewModel.PasteSelected(plainText);
    }

    private void OnPreviewKeyDown(object? sender, KeyEventArgs e)
    {
        switch (e.Key)
        {
            case Key.Escape:
                Hide();
                e.Handled = true;
                break;
            case Key.Enter:
                PasteSelected(e.KeyModifiers.HasFlag(KeyModifiers.Alt));
                e.Handled = true;
                break;
            case Key.Left:
                _viewModel.MoveSelection(-1);
                e.Handled = true;
                break;
            case Key.Right:
                _viewModel.MoveSelection(1);
                e.Handled = true;
                break;
            case Key.Up:
                _viewModel.MoveSelection(-1);
                e.Handled = true;
                break;
            case Key.Down:
                _viewModel.MoveSelection(1);
                e.Handled = true;
                break;
            case Key.Delete:
            case Key.Back:
                if (!SearchBox.IsFocused)
                {
                    _viewModel.DeleteSelected();
                    e.Handled = true;
                }
                break;
            case Key.Space:
                if (!SearchBox.IsFocused)
                {
                    _viewModel.CopySelected();
                    e.Handled = true;
                }
                break;
        }
    }

    private void OnChipClick(object? sender, RoutedEventArgs e)
    {
        if ((sender as Control)?.Tag is ChipViewModel chip)
        {
            _viewModel.SelectChip(chip);
            e.Handled = true;
        }
    }

    private void OnCardPressed(object? sender, PointerPressedEventArgs e)
    {
        if ((sender as Control)?.DataContext is not CardItemViewModel card) return;
        var index = _viewModel.Cards.IndexOf(card);
        _viewModel.SelectedIndex = index;
        if (e.ClickCount >= 2)
        {
            PasteSelected();
            e.Handled = true;
        }
    }
}
