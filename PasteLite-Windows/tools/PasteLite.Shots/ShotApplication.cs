using Avalonia;
using Avalonia.Controls;
using Avalonia.Markup.Xaml;

namespace PasteLite.Shots;

/// <summary>离屏渲染专用 Application：只加载样式，不启动托盘/热键/窗口服务。</summary>
public sealed class ShotApplication : Application
{
    public override void Initialize() => AvaloniaXamlLoader.Load(this);
}
