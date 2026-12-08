using PasteLite.Core;

namespace PasteLite.App.Views;

/// <summary>
/// 卡片图标用的矢量几何（16×16 坐标系）。用路径而不是图标字体，
/// 好处是三端显示一致、不依赖 Segoe Fluent Icons / SF Symbols 是否存在。
/// </summary>
public static class GlyphPaths
{
    public const string Text = "M3,4.6 H13 M3,8 H13 M3,11.4 H9.6";

    public const string RichText = "M3,4.6 H13 M3,8 H13 M3,11.4 H9.6 M11,10.4 H13";

    public const string Link =
        "M9.4,6.6 A2.1,2.1 0 1 1 6.6,9.4 M6.6,9.4 A2.1,2.1 0 1 1 9.4,6.6 " +
        "M6.4,9.6 L4.6,11.4 M9.6,6.4 L11.4,4.6";

    public const string Image =
        "M3.6,4 H12.4 A1.4,1.4 0 0 1 13.8,5.4 V10.6 A1.4,1.4 0 0 1 12.4,12 H3.6 " +
        "A1.4,1.4 0 0 1 2.2,10.6 V5.4 A1.4,1.4 0 0 1 3.6,4 Z " +
        "M2.4,11.6 L6.4,7.2 L9.4,10.6 M11.4,6.6 A1,1 0 1 1 11.401,6.6";

    public const string File =
        "M4.4,2.8 H9.4 L11.8,5.2 V13.2 H4.4 Z M9.4,2.8 V5.2 H11.8";

    public const string Pdf = "M4.4,2.8 H9.4 L11.8,5.2 V13.2 H4.4 Z M6.4,10.4 H9.8";

    public const string Color = "M8,4.2 A3.8,3.8 0 1 1 7.999,4.2 M8,4.2 A1.8,1.8 0 1 0 8.001,4.2";

    public const string Bolt = "M9.2,2.4 L5.4,8.8 H7.8 L6.8,13.6 L10.8,7.2 H8.4 Z";

    public const string Gear =
        "M8,5.6 A2.4,2.4 0 1 1 7.999,5.6 M8,2.4 L8.6,3.9 L10.2,3.3 L10.9,4.8 L12.5,4.8 L12.5,6.6 " +
        "L13.8,7.4 L13.1,9.1 L13.8,10.6 L12.3,11.4 L12.1,13.2 L10.4,13.2 L9.6,14.4 L8.1,13.7 " +
        "L6.6,14.4 L5.6,13.1 L3.9,13.2 L3.7,11.4 L2.2,10.6 L2.9,8.9 L2.2,7.4 L3.7,6.6 L3.9,4.8 L5.6,4.8 L6.6,3.5 L8.1,2.8";

    public const string Queue = "M3.2,4.4 H12.8 M3.2,8 H12.8 M3.2,11.6 H8.6";

    public const string Search = "M7.4,2.6 A4.8,4.8 0 1 1 7.399,2.6 M10.9,10.9 L14.2,14.2";

    public static string For(ClipKind kind) => kind switch
    {
        ClipKind.Text => Text,
        ClipKind.RichText => RichText,
        ClipKind.Link => Link,
        ClipKind.Image => Image,
        ClipKind.Color => Color,
        ClipKind.Pdf => Pdf,
        ClipKind.File => File,
        _ => Text
    };
}
