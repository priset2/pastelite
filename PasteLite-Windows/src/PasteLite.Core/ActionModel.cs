using System;
using System.Collections.Generic;
using System.Linq;

namespace PasteLite.Core;

public enum ActionParameterKind { Number, Toggle, Choice }

public enum ActionValueKind { Number, Toggle, Choice }

/// <summary>一次动作的参数取值：数值（音量）、开关（深色模式）、选项（保持唤醒时长）。</summary>
public sealed class ActionValue
{
    public ActionValueKind Kind { get; private set; } = ActionValueKind.Number;
    public double Number { get; private set; }
    public bool Toggle { get; private set; }
    public string Choice { get; private set; } = "";

    public static ActionValue OfNumber(double value) => new() { Kind = ActionValueKind.Number, Number = value };
    public static ActionValue OfToggle(bool value) => new() { Kind = ActionValueKind.Toggle, Toggle = value };
    public static ActionValue OfChoice(string value) => new() { Kind = ActionValueKind.Choice, Choice = value ?? "" };

    public double? AsNumber => Kind == ActionValueKind.Number ? Number : null;
    public bool? AsBool => Kind == ActionValueKind.Toggle ? Toggle : null;
    public string? AsChoice => Kind == ActionValueKind.Choice ? Choice : null;

    public ActionValue Copy() => Kind switch
    {
        ActionValueKind.Number => OfNumber(Number),
        ActionValueKind.Toggle => OfToggle(Toggle),
        _ => OfChoice(Choice)
    };
}

public sealed class ActionChoice
{
    public string Id { get; set; } = "";
    public string Title { get; set; } = "";
    public string? Detail { get; set; }

    public ActionChoice() { }
    public ActionChoice(string id, string title, string? detail = null)
    {
        Id = id; Title = title; Detail = detail;
    }
}

/// <summary>动作参数：决定卡片如何展示与调整。</summary>
public sealed class ActionParameter
{
    public ActionParameterKind Kind { get; set; }
    public string Name { get; set; } = "";
    public string Unit { get; set; } = "";
    public double MinValue { get; set; }
    public double MaxValue { get; set; } = 100;
    public double Step { get; set; } = 1;
    public double NumberDefault { get; set; } = 50;
    public bool BoolDefault { get; set; }
    public List<ActionChoice> Options { get; set; } = new();
    public string ChoiceDefault { get; set; } = "";

    public static ActionParameter Number(string name, string unit = "%", double min = 0, double max = 100,
        double step = 1, double defaultValue = 50) =>
        new() { Kind = ActionParameterKind.Number, Name = name, Unit = unit, MinValue = min, MaxValue = max,
            Step = step, NumberDefault = defaultValue };

    public static ActionParameter Toggle(string name, bool defaultValue = false) =>
        new() { Kind = ActionParameterKind.Toggle, Name = name, BoolDefault = defaultValue };

    public static ActionParameter Choice(string name, IEnumerable<ActionChoice> options, string defaultValue) =>
        new() { Kind = ActionParameterKind.Choice, Name = name, Options = options.ToList(),
            ChoiceDefault = defaultValue.Length == 0 ? options.FirstOrDefault()?.Id ?? "" : defaultValue };

    public ActionValue DefaultValue => Kind switch
    {
        ActionParameterKind.Number => ActionValue.OfNumber(NumberDefault),
        ActionParameterKind.Toggle => ActionValue.OfToggle(BoolDefault),
        _ => ActionValue.OfChoice(ChoiceDefault.Length == 0 ? Options.FirstOrDefault()?.Id ?? "" : ChoiceDefault)
    };

    /// <summary>把任意取值规范化为该参数允许的取值。</summary>
    public ActionValue Normalize(ActionValue? value)
    {
        switch (Kind)
        {
            case ActionParameterKind.Number:
                return ActionValue.OfNumber(Math.Clamp(value?.AsNumber ?? NumberDefault, MinValue, MaxValue));
            case ActionParameterKind.Toggle:
                return ActionValue.OfToggle(value?.AsBool ?? BoolDefault);
            default:
                var raw = value?.AsChoice ?? ChoiceDefault;
                return ActionValue.OfChoice(Options.Any(o => o.Id == raw) ? raw : Options.FirstOrDefault()?.Id ?? "");
        }
    }

    /// <summary>展示文案：50% / 已开启 / 1 小时。</summary>
    public string Text(ActionValue? value)
    {
        var normalized = Normalize(value);
        return normalized.Kind switch
        {
            ActionValueKind.Number => normalized.Number == Math.Round(normalized.Number)
                ? $"{(int)normalized.Number}{Unit}"
                : normalized.Number.ToString("0.0", System.Globalization.CultureInfo.InvariantCulture) + Unit,
            ActionValueKind.Toggle => normalized.Toggle ? "已开启" : "已关闭",
            _ => Options.FirstOrDefault(o => o.Id == normalized.Choice)?.Title ?? normalized.Choice
        };
    }
}

/// <summary>功能模块对外暴露的一类动作（如「系统音量」）。</summary>
public sealed class ActionDefinition
{
    public string Id { get; set; } = "";
    public string Title { get; set; } = "";
    public List<string> Keywords { get; set; } = new();
    public string Symbol { get; set; } = "";
    public string Category { get; set; } = "";
    public ActionParameter? Parameter { get; set; }
    public bool IsDestructive { get; set; }
    public string? Hint { get; set; }

    /// <summary>动作需要执行时可能弹权限提示，打开面板时不主动读状态。</summary>
    public bool StateNeedsConsent { get; set; }

    public string SearchableText =>
        string.Join("\n", new[] { Id, Title, Category, Hint ?? "" }.Concat(Keywords));

    public ActionDefinition() { }

    public ActionDefinition(string id, string title, string symbol, string category,
        IEnumerable<string>? keywords = null, ActionParameter? parameter = null,
        bool isDestructive = false, string? hint = null)
    {
        Id = id; Title = title; Symbol = symbol; Category = category;
        Keywords = keywords?.ToList() ?? new List<string>();
        Parameter = parameter; IsDestructive = isDestructive; Hint = hint;
    }
}

/// <summary>执行过的动作卡片：一张可以再次"粘贴执行"的实例。</summary>
public sealed class ActionCard
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public string ActionId { get; set; } = "";
    public string Title { get; set; } = "";
    public ActionValue Value { get; set; } = ActionValue.OfNumber(0);
    public DateTimeOffset CreatedAt { get; set; } = DateTimeOffset.Now;
    public string? SourceName { get; set; }
    public int? UseCount { get; set; }

    public string DisplayValue => Value.Kind switch
    {
        ActionValueKind.Number => Value.Number.ToString("0.##", System.Globalization.CultureInfo.InvariantCulture),
        ActionValueKind.Toggle => Value.Toggle ? "开" : "关",
        _ => Value.Choice
    };
}
