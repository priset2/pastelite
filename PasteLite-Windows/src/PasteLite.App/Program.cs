using System;
using Avalonia;

namespace PasteLite.App;

internal static class Program
{
    [STAThread]
    public static void Main(string[] args)
    {
        BuildAvaloniaApp().StartWithClassicDesktopLifetime(args);
    }

    public static AppBuilder BuildAvaloniaApp() =>
        AppBuilder.Configure<PasteLiteApplication>()
            .UsePlatformDetect()
            .WithInterFont()
            .LogToTrace();
}
