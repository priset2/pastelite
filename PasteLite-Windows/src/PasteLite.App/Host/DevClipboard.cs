using System;
using System.Threading.Tasks;
using Avalonia.Input.Platform;
using Avalonia.Threading;
using PasteLite.Core;

namespace PasteLite.App.Host;

/// <summary>
/// 非 Windows 的预览用剪贴板：用 Avalonia 的剪贴板 API 轮询文本。
/// 只为实现界面能在这台 Mac 上跑起来做视觉验证，不参与正式交付。
/// </summary>
internal sealed class DevClipboard : IClipboardService
{
    private ClipboardPayload _last = new();
    private string? _lastText;
    private DispatcherTimer? _timer;
    private Func<IClipboard?>? _clipboardProvider;

    public ClipboardPayload Read() => _last;

    public void Write(ClipItem item, bool plainTextOnly = false) => WriteText(item.Text ?? item.Body);

    public void WriteText(string text)
    {
        _lastText = text;
        _last = new ClipboardPayload { Text = text };
        _ = SetAsync(text);
    }

    private async Task SetAsync(string text)
    {
        try
        {
            var clipboard = _clipboardProvider?.Invoke();
            if (clipboard is not null) await clipboard.SetTextAsync(text);
        }
        catch { }
    }

    public event EventHandler<ClipboardPayload>? Changed;

    public void Start(Action<ClipboardPayload> onChanged, Func<IClipboard?> provider)
    {
        _clipboardProvider = provider;
        _timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(700) };
        _timer.Tick += async (_, _) => await Poll(onChanged);
        _timer.Start();
    }

    private async Task Poll(Action<ClipboardPayload> onChanged)
    {
        try
        {
            var clipboard = _clipboardProvider?.Invoke();
            if (clipboard is null) return;
            var text = await clipboard.GetTextAsync();
            if (string.IsNullOrEmpty(text) || text == _lastText) return;
            _lastText = text;
            var payload = new ClipboardPayload { Text = text, SourceName = "剪贴板" };
            _last = payload;
            onChanged(payload);
        }
        catch { }
    }
}
