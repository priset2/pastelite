using System;
using System.IO;
using System.Threading;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Media;
using Avalonia.Media.Fonts;
using Avalonia.Headless;
using Avalonia.Threading;
using PasteLite.App.Host;
using PasteLite.App.Views;

namespace PasteLite.Shots;

/// <summary>
/// 离屏渲染截图工具：用 Avalonia Headless + Skia 把面板/设置/队列渲染成 PNG，
/// 不弹真窗口、不抢焦点，方便在开发机上迭代视觉。
/// 用法：dotnet run --project tools/PasteLite.Shots -- &lt;输出目录&gt;
/// </summary>
public static class Program
{
    public static int Main(string[] args)
    {
        var output = args.Length > 0 ? args[0] : "shots";
        Directory.CreateDirectory(output);

        var fonts = new FontManagerOptions { DefaultFamilyName = "PingFang SC" };

        AppBuilder.Configure<ShotApplication>()
            .With(fonts)
            .UseSkia()
            .UseHeadless(new AvaloniaHeadlessPlatformOptions { UseHeadlessDrawing = false })
            .SetupWithoutStarting();

        var host = AppHost.Create();

        var panel = new PanelWindow(host.Service, host.AttachmentDirectory, () => { }, () => { });
        panel.ReflectSettings();
        Capture(panel, 1044, 356, Path.Combine(output, "panel.png"));

        Capture(new StackWindow(host.Service, () => { }), 460, 560, Path.Combine(output, "stack.png"));
        Capture(new SettingsWindow(host, () => { }), 780, 640, Path.Combine(output, "settings.png"));

        Console.WriteLine($"shots written to {Path.GetFullPath(output)}");
        return 0;
    }

    private static void Capture(Window window, int width, int height, string path)
    {
        window.Width = width;
        window.Height = height;
        window.Show();
        Pump();
        window.Measure(new Size(width, height));
        window.Arrange(new Rect(0, 0, width, height));
        Pump();
        var frame = window.CaptureRenderedFrame();
        if (frame is null)
        {
            Console.WriteLine($"capture failed: {Path.GetFileName(path)}");
        }
        else
        {
            frame.Save(path);
        }
        window.Close();
        Pump();
    }

    private static void Pump()
    {
        for (var i = 0; i < 4; i++)
        {
            Dispatcher.UIThread.RunJobs();
            Thread.Sleep(20);
        }
    }
}
