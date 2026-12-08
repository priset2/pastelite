using System;
using System.Collections.Generic;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace PasteLite.Core;

/// <summary>剪贴板类型在 JSON 里写成 "text" / "richText" / "file"，与 macOS 端 schema 一致。</summary>
public sealed class ClipKindJsonConverter : JsonConverter<ClipKind>
{
    public override ClipKind Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
    {
        var raw = reader.GetString();
        return ClipKindExtensions.FromWire(raw) ?? ClipKind.Text;
    }

    public override void Write(Utf8JsonWriter writer, ClipKind value, JsonSerializerOptions options) =>
        writer.WriteStringValue(value.ToWire());
}

public sealed class ActionValueJsonConverter : JsonConverter<ActionValue>
{
    public override ActionValue Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
    {
        if (reader.TokenType == JsonTokenType.Number) return ActionValue.OfNumber(reader.GetDouble());
        using var doc = JsonDocument.ParseValue(ref reader);
        var root = doc.RootElement;
        if (root.ValueKind == JsonValueKind.Number) return ActionValue.OfNumber(root.GetDouble());
        var kind = root.TryGetProperty("kind", out var kindElement) ? kindElement.GetString() : null;
        return kind switch
        {
            "toggle" => ActionValue.OfToggle(root.TryGetProperty("toggle", out var t) && t.GetBoolean()),
            "choice" => ActionValue.OfChoice(root.TryGetProperty("choice", out var c) ? c.GetString() ?? "" : ""),
            _ => ActionValue.OfNumber(root.TryGetProperty("number", out var n) ? n.GetDouble() : 0)
        };
    }

    public override void Write(Utf8JsonWriter writer, ActionValue value, JsonSerializerOptions options)
    {
        writer.WriteStartObject();
        switch (value.Kind)
        {
            case ActionValueKind.Toggle:
                writer.WriteString("kind", "toggle");
                writer.WriteBoolean("toggle", value.Toggle);
                break;
            case ActionValueKind.Choice:
                writer.WriteString("kind", "choice");
                writer.WriteString("choice", value.Choice);
                break;
            default:
                writer.WriteString("kind", "number");
                writer.WriteNumber("number", value.Number);
                break;
        }
        writer.WriteEndObject();
    }
}

/// <summary>统一 JSON 约定：camelCase、忽略 null、枚举按字符串。</summary>
public static class JsonCodec
{
    public static JsonSerializerOptions Options { get; } = Create();

    private static JsonSerializerOptions Create()
    {
        var options = new JsonSerializerOptions
        {
            PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
            PropertyNameCaseInsensitive = true,
            DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
            WriteIndented = true,
            ReadCommentHandling = JsonCommentHandling.Skip,
            AllowTrailingCommas = true,
            Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping
        };
        options.Converters.Add(new ClipKindJsonConverter());
        options.Converters.Add(new ActionValueJsonConverter());
        return options;
    }

    public static T? Parse<T>(string json) where T : class
    {
        try { return JsonSerializer.Deserialize<T>(json, Options); }
        catch { return null; }
    }

    public static string Serialize<T>(T value) => JsonSerializer.Serialize(value, Options);
}

/// <summary>磁盘上的历史文件。字段名与 macOS 端 history.json 对齐，方便将来互相导入。</summary>
public sealed class HistoryFile
{
    public int Version { get; set; } = 2;
    public List<ClipItem> Items { get; set; } = new();
    public List<ActionCard> Actions { get; set; } = new();
}

public sealed class CategoryFile
{
    public int Version { get; set; } = 1;
    public List<ClipCategory> Categories { get; set; } = new();
}

public sealed class RuleFile
{
    public int Version { get; set; } = 1;
    public List<AutomationRule> Rules { get; set; } = new();
}

public sealed class StackFile
{
    public int Version { get; set; } = 1;
    public List<StackEntry> Entries { get; set; } = new();
}

public sealed class ActionCardFile
{
    public int Version { get; set; } = 1;
    public List<ActionCard> Actions { get; set; } = new();
}
