import Foundation

// MARK: - Schema

/// The JSON Schema sent to providers for AI output: a strict subset of spec v1 (every object
/// lists all its properties as required, optional ones are nullable, no extra properties), with
/// one object shape per layer type. Only keywords every provider's structured output takes:
/// `type`, `properties`, `required`, `additionalProperties`, `enum`, `items`, `anyOf`. Ranges,
/// colors, bindings and the layer limit are enforced by `SpecValidator` afterwards.
public enum AIWidgetSchema {
    /// `inventory` comes first alphabetically after `background`/`family`/`fields`, so
    /// models write the element list before the layers. `review` adds `differences`.
    public static func schema(mode: GenerationMode, review: Bool = false) -> JSONValue {
        var properties: [String: JSONValue] = [
            "specVersion": JSONSchema.integer,
            "inventory": JSONSchema.array(JSONSchema.string),
            // Prompt v5 (ADR-027): what each element shows and does; ids come from the catalog.
            "wiring": JSONSchema.array(JSONSchema.object([
                "element": JSONSchema.string, "shows": nullableString, "tap": nullableEnum(aiActions),
                "states": nullableEnum(Capabilities.stateSets.map(\.id)), "decorative": nullableString,
            ])),
            "name": JSONSchema.object(["en": JSONSchema.string, "ar": JSONSchema.string]),
            "family": JSONSchema.enumeration(SpecFamily.allCases.map(\.rawValue)),
            "theme": JSONSchema.enumeration(SpecTheme.allCases.map(\.rawValue)),
            // ADR-066: positions are copied as seen; an Arabic image is turned around by the app.
            "imageDirection": nullableEnum(["ltr", "rtl"]),
            "palette": JSONSchema.object(["bg": JSONSchema.string, "fg": JSONSchema.string, "accent": JSONSchema.string]),
            // ADR-029: the card's own shape, ratio and corners; layer frames are in its canvas.
            "card": JSONSchema.object([
                "shape": JSONSchema.enumeration(CardSpec.Shape.allCases.map(\.rawValue)),
                "aspect": JSONSchema.nullable(JSONSchema.number(minimum: 0.15, maximum: 7)),
                "cornerRadius": JSONSchema.nullable(JSONSchema.number(minimum: 0, maximum: 200)),
                "orientation": nullableEnum(CardSpec.Orientation.allCases.map(\.rawValue)),
                "bumps": JSONSchema.nullable(JSONSchema.integer(minimum: 5, maximum: 24)),
            ]),
            "background": JSONSchema.object([
                "type": JSONSchema.enumeration(["solid", "gradient", "glass"]),
                "color": nullableString,
                "colors": JSONSchema.nullable(JSONSchema.array(JSONSchema.string)),
                "angle": nullableNumber,
                "outerColor": nullableString,
            ]),
            "state": JSONSchema.array(JSONSchema.object([
                "key": JSONSchema.string, "initial": nullableNumber, "min": nullableNumber, "max": nullableNumber,
                "goal": nullableNumber, "formula": nullableString, "reset": nullableEnum(StateVariable.Reset.allCases.map(\.rawValue)),
                "type": nullableEnum(StateVariable.Kind.allCases.map(\.rawValue)), "options": JSONSchema.nullable(JSONSchema.array(localized, maxItems: 12)),
                "every": nullableNumber, "weekStart": nullableEnum(StateVariable.WeekStart.allCases.map(\.rawValue)),
            ]), maxItems: StateCheck.maxVariables),
            "fields": JSONSchema.array(JSONSchema.object([
                "key": JSONSchema.string,
                "type": JSONSchema.enumeration(["text", "date", "url", "shortcut", "timezone", "app", "ticker", "image", "number"]),
                "label": localized,
                "default": JSONSchema.nullable(localized),
            ])),
            "layers": JSONSchema.array(JSONSchema.anyOf(layerShapes(mode: mode)), minItems: 1, maxItems: SpecValidator.maxLayers + 24),
        ]
        if review { properties["differences"] = JSONSchema.array(JSONSchema.string) }
        return JSONSchema.object(properties)
    }

    /// ADR-029: every widget of an image in one reply.
    public static func many(mode: GenerationMode) -> JSONValue {
        JSONSchema.object(["specVersion": JSONSchema.integer, "widgets": JSONSchema.array(schema(mode: mode), minItems: 1, maxItems: 40)])
    }

    /// Catalog action ids AI output may use.
    static var aiActions: [String] { Capabilities.actions.filter(\.ai).map(\.id) }
    /// Whitelisted symbols plus the live icon bindings.
    static var symbols: [String] {
        Icons.whitelist.keys.sorted() + Capabilities.bindings.filter { $0.ai && $0.type == "symbol" }.map { "{{\($0.id)}}" }
    }

    /// A visible text: one string when both languages are the same, else `{en, ar}` (ADR-029).
    static let localized = JSONSchema.anyOf([JSONSchema.string, JSONSchema.object(["en": JSONSchema.string, "ar": JSONSchema.string])])
    static let gradient = JSONSchema.object([
        "type": JSONSchema.enumeration(SpecGradient.Kind.allCases.map(\.rawValue)),
        "colors": JSONSchema.array(JSONSchema.string, minItems: 2, maxItems: 4),
        "angle": nullableNumber,
    ])
    /// A color or a gradient.
    static let paint = JSONSchema.nullable(JSONSchema.anyOf([JSONSchema.string, gradient]))
    static let nullableInt = JSONSchema.nullable(JSONSchema.integer)
    static let nullableString = JSONSchema.nullable(JSONSchema.string)
    static let nullableNumber = JSONSchema.nullable(JSONSchema.number)
    static let frame = JSONSchema.object(["x": JSONSchema.number, "y": JSONSchema.number, "w": JSONSchema.number, "h": JSONSchema.number])

    static let font = JSONSchema.object([
        "family": JSONSchema.enumeration(FontRegistry.families),
        "size": JSONSchema.number(minimum: SpecValidator.minAIFontSize, maximum: SpecValidator.fontSizes.upperBound),
        "weight": nullableEnum(FontWeightName.allCases.map(\.rawValue)),
    ])

    static func nullableEnum(_ values: [String]) -> JSONValue {
        JSONSchema.nullable(JSONSchema.enumeration(values))
    }

    /// One shape per layer type: `type` fixed, the common properties, then its own.
    static func layer(_ type: String, _ properties: [String: JSONValue]) -> JSONValue {
        var all = properties
        all["type"] = JSONSchema.enumeration([type])
        all["frame"] = frame
        all["opacity"] = nullableNumber
        all["mirror"] = JSONSchema.nullable(JSONSchema.boolean)
        all["when"] = nullableString
        all["rotation"] = JSONSchema.nullable(JSONSchema.anyOf([JSONSchema.number, JSONSchema.string]))
        return JSONSchema.object(all)
    }

    /// A stack's child: no frame, an optional size instead (M6.1).
    static func child(_ type: String, _ properties: [String: JSONValue]) -> JSONValue {
        var all = properties
        all["type"] = JSONSchema.enumeration([type])
        all["width"] = nullableNumber
        all["height"] = nullableNumber
        all["when"] = nullableString
        all["rotation"] = JSONSchema.nullable(JSONSchema.anyOf([JSONSchema.number, JSONSchema.string]))
        return JSONSchema.object(all)
    }

    static let textProperties: [String: JSONValue] = [
        "value": JSONSchema.nullable(localized),
        "font": font,
        "color": JSONSchema.string,
        "align": nullableEnum(TextAlign.allCases.map(\.rawValue)),
        "maxLines": JSONSchema.nullable(JSONSchema.integer(minimum: 1, maximum: 10)),
        "live": JSONSchema.nullable(JSONSchema.object([
            "kind": JSONSchema.enumeration(["timer", "relative", "time"]),
            "target": nullableString,
        ])),
        // ADR-029
        "case": nullableEnum(TextCase.allCases.map(\.rawValue)),
        "minScale": JSONSchema.nullable(JSONSchema.number(minimum: 0.3, maximum: 1)),
        "tracking": nullableNumber,
        "spans": JSONSchema.nullable(JSONSchema.array(JSONSchema.object([
            "text": localized, "font": JSONSchema.nullable(font), "color": nullableString,
            "baselineOffset": nullableNumber, "case": nullableEnum(TextCase.allCases.map(\.rawValue)), "tracking": nullableNumber,
        ]), minItems: 1, maxItems: SpecValidator.maxSpans)),
        "path": JSONSchema.nullable(JSONSchema.object(["arc": nullableNumber, "start": nullableNumber,
                                                      "inside": JSONSchema.nullable(JSONSchema.boolean)])),
    ]
    static let shapeProperties: [String: JSONValue] = [
        "kind": JSONSchema.enumeration(ShapeLayer.Kind.allCases.map(\.rawValue)),
        "fill": paint,
        "stroke": JSONSchema.nullable(JSONSchema.object([
            "color": JSONSchema.string, "width": JSONSchema.number,
            "dash": JSONSchema.nullable(JSONSchema.array(JSONSchema.number, maxItems: 8)),
        ])),
        "cornerRadius": nullableNumber,
        "glass": JSONSchema.nullable(JSONSchema.boolean),
        // ADR-029
        "points": JSONSchema.nullable(JSONSchema.array(JSONSchema.array(JSONSchema.number, minItems: 2, maxItems: 2),
                                                       minItems: 3, maxItems: 16)),
        "sides": JSONSchema.nullable(JSONSchema.integer(minimum: 3, maximum: 24)),
        "innerRatio": JSONSchema.nullable(JSONSchema.number(minimum: 0, maximum: 0.95)),
        "startAngle": nullableNumber, "endAngle": nullableNumber, "progress": nullableString,
        "direction": nullableEnum(ShapeLayer.Direction.allCases.map(\.rawValue)),
    ]
    static let iconProperties: [String: JSONValue] = [
        // ADR-029: any SF Symbol name (the common ones are listed in the prompt) or a symbol binding.
        "symbol": JSONSchema.string(pattern: "^([a-z0-9]+(\\.[a-z0-9]+)*|\\{\\{[a-zA-Z0-9_.<>]+\\}\\})$"),
        "size": JSONSchema.number(minimum: 4, maximum: 200),
        "color": JSONSchema.string,
        "style": nullableEnum(IconStyle.forAI.map(\.rawValue)),
    ]
    static let ringProperties: [String: JSONValue] = [
        "progress": JSONSchema.string, "color": JSONSchema.string, "trackColor": nullableString,
        "lineWidth": JSONSchema.number,
        // ADR-035: gauges.
        "sweep": nullableNumber, "ticks": JSONSchema.nullable(JSONSchema.integer(minimum: 2, maximum: 60)), "needle": nullableString,
    ]
    static let progressBarProperties: [String: JSONValue] = [
        "progress": JSONSchema.string, "color": JSONSchema.string, "trackColor": nullableString,
        "segments": JSONSchema.nullable(JSONSchema.integer(minimum: 1, maximum: 60)), "cornerRadius": nullableNumber,
        "vertical": JSONSchema.nullable(JSONSchema.boolean),
        "knob": JSONSchema.nullable(JSONSchema.object(["size": nullableNumber, "color": nullableString])),
        // ADR-035: timelines.
        "markers": nullableString, "markerColor": nullableString,
    ]

    static func stackProperties(children: [JSONValue]) -> [String: JSONValue] {
        [
            "axis": JSONSchema.enumeration(StackLayer.Axis.allCases.map(\.rawValue)),
            "spacing": JSONSchema.nullable(JSONSchema.number(minimum: 0, maximum: 100)),
            "padding": JSONSchema.nullable(JSONSchema.number(minimum: 0, maximum: 100)),
            "alignItems": nullableEnum(StackLayer.Align.allCases.map(\.rawValue)),
            "justify": nullableEnum(StackLayer.Align.allCases.map(\.rawValue)),
            "columns": JSONSchema.nullable(JSONSchema.integer(minimum: 1, maximum: 8)),
            // ADR-029: radial stacks.
            "radius": nullableNumber, "startAngle": nullableNumber,
            "sweep": JSONSchema.nullable(JSONSchema.number(minimum: 0, maximum: 360)),
            "rotateChildren": JSONSchema.nullable(JSONSchema.boolean),
            // The validator's limit, mirrored (PDF: "layers[2].children: must be between 1 and 12").
            "children": JSONSchema.array(JSONSchema.anyOf(children), minItems: 1, maxItems: SpecValidator.maxChildren),
        ]
    }

    static var dotGridProperties: [String: JSONValue] {
        [
            "rows": JSONSchema.integer(minimum: 1, maximum: SpecValidator.maxGridSide),
            "cols": JSONSchema.integer(minimum: 1, maximum: SpecValidator.maxGridSide),
            "dotSize": JSONSchema.number(minimum: 0.5, maximum: 60), "gap": JSONSchema.number(minimum: 0, maximum: 60),
            "onColor": JSONSchema.string, "offColor": JSONSchema.string, "values": JSONSchema.string,
            "highlightColor": nullableString,
            "levelColors": JSONSchema.nullable(JSONSchema.array(JSONSchema.string, minItems: 1, maxItems: 10)),
            "mask": nullableEnum(DotGridLayer.DotMask.allCases.map(\.rawValue)),
            "sizeByLevel": JSONSchema.nullable(JSONSchema.boolean),
            "order": nullableEnum(DotGridLayer.DotOrder.allCases.map(\.rawValue)),
            "fade": nullableEnum(DotGridLayer.DotFade.allCases.map(\.rawValue)),
        ]
    }

    /// What a stack holds: texts and small pieces, plus (one level down) another stack.
    static func childShapes(nested: Bool) -> [JSONValue] {
        var shapes = [
            child("text", textProperties), child("icon", iconProperties), child("shape", shapeProperties),
            child("ring", ringProperties), child("progressBar", progressBarProperties),
            child("dotGrid", dotGridProperties), child("spacer", ["minLength": nullableNumber]),
        ]
        if nested { shapes.append(child("stack", stackProperties(children: childShapes(nested: false)))) }
        return shapes
    }

}

extension AIWidgetSchema {
    private static var drawingShapes: [JSONValue] {
        [
            layer("stack", stackProperties(children: childShapes(nested: true))),
            layer("shape", shapeProperties),
            layer("icon", iconProperties),
            // Only for text on an arc (ADR-029); every other text sits in a stack.
            layer("text", textProperties),
            layer("analogClock", [
                "style": nullableEnum(AnalogClockLayer.Style.allCases.map(\.rawValue)),
                "faceColor": nullableString, "tickColor": nullableString, "hourColor": nullableString,
                "minuteColor": nullableString, "accentColor": nullableString,
                "hourWidth": nullableNumber, "minuteWidth": nullableNumber, "hourLength": nullableNumber, "minuteLength": nullableNumber,
                "handCap": nullableEnum(AnalogClockLayer.HandCap.allCases.map(\.rawValue)),
                "ticks": nullableEnum(AnalogClockLayer.Ticks.allCases.map(\.rawValue)),
                "seconds": nullableEnum(AnalogClockLayer.Seconds.allCases.map(\.rawValue)),
                "centerDot": JSONSchema.nullable(JSONSchema.boolean),
            ]),
            layer("dotGrid", dotGridProperties),
            layer("dotBars", [
                "bars": JSONSchema.integer(minimum: 1, maximum: 31), "maxDots": JSONSchema.integer(minimum: 1, maximum: 24),
                "values": JSONSchema.string,
                "color": JSONSchema.string, "offColor": nullableString, "labels": JSONSchema.nullable(localized),
                "highlightColor": nullableString,
            ]),
            layer("ring", ringProperties),
        ]
    }

    private static var plotShapes: [JSONValue] {
        [
            layer("forecastRow", [
                "days": JSONSchema.integer(minimum: 1, maximum: 8), "color": JSONSchema.string,
                "mode": nullableEnum(ForecastRowLayer.Mode.allCases.map(\.rawValue)), "font": JSONSchema.nullable(font),
                "iconStyle": nullableEnum(IconStyle.forAI.map(\.rawValue)), "showLow": JSONSchema.nullable(JSONSchema.boolean),
                "dividerColor": nullableString, "labelColor": nullableString, "showIcons": JSONSchema.nullable(JSONSchema.boolean),
            ]),
            // ADR-029.
            layer("chart", [
                "kind": JSONSchema.enumeration(ChartLayer.Kind.allCases.map(\.rawValue)), "values": JSONSchema.string,
                "color": JSONSchema.string, "fill": paint, "lineWidth": nullableNumber,
                "barWidth": JSONSchema.nullable(JSONSchema.number(minimum: 0.05, maximum: 1)), "cornerRadius": nullableNumber,
                "baseline": nullableString, "baselineColor": nullableString, "min": nullableNumber, "max": nullableNumber,
                "highlight": nullableEnum(ChartLayer.Highlight.allCases.map(\.rawValue)), "highlightColor": nullableString,
                "xLabels": JSONSchema.nullable(localized), "yLabels": JSONSchema.nullable(localized),
                "labelFont": JSONSchema.nullable(font),
                "labelColor": nullableString, "downColor": nullableString,
            ]),
        ]
    }

    private static var controlShapes: [JSONValue] {
        [
            layer("button", ["action": JSONSchema.enumeration(aiActions), "arg": nullableString, "label": JSONSchema.nullable(localized)]),
            // ADR-028: built from the catalog, so a new set needs no schema edit.
            layer("states", [
                "set": JSONSchema.enumeration(Capabilities.stateSets.map(\.id)), "value": nullableString,
                "color": nullableString, "accent": nullableString, "dim": nullableString,
            ]),
            // ADR-019.
            layer("calendarMonth", [
                "font": font, "color": JSONSchema.string,
                "titleFormat": nullableEnum(CalendarMonthLayer.TitleFormat.allCases.map(\.rawValue)),
                "titleCase": nullableEnum(CalendarMonthLayer.TitleCase.allCases.map(\.rawValue)),
                "titleFont": JSONSchema.nullable(font), "titleColor": nullableString,
                "titleAlign": nullableEnum(TextAlign.allCases.map(\.rawValue)),
                "weekdays": nullableEnum(CalendarMonthLayer.WeekdayStyle.allCases.map(\.rawValue)),
                "weekdayFont": JSONSchema.nullable(font), "weekdayColor": nullableString,
                "weekStart": nullableEnum(CalendarMonthLayer.WeekStart.allCases.map(\.rawValue)),
                "weekendDays": JSONSchema.nullable(JSONSchema.array(JSONSchema.enumeration(CalendarMonthLayer.weekdayKeys))),
                "weekendColor": nullableString,
                "todayStyle": nullableEnum(CalendarMonthLayer.TodayStyle.allCases.map(\.rawValue)),
                "todayColor": nullableString, "todayTextColor": nullableString,
                "otherDays": nullableEnum(CalendarMonthLayer.OtherDays.allCases.map(\.rawValue)),
                "rows": nullableEnum(CalendarMonthLayer.Rows.allCases.map(\.rawValue)),
            ]),
            layer("list", [
                "items": JSONSchema.array(JSONSchema.object([
                    "title": localized, "detail": JSONSchema.nullable(localized),
                    "subtitle": JSONSchema.nullable(localized), "detail2": JSONSchema.nullable(localized),
                    "icon": nullableString,
                    "color": nullableString, "done": nullableString,
                ]), minItems: 1, maxItems: ListLayer.maxItems),
                "font": font, "color": JSONSchema.string, "detailColor": nullableString,
                "marker": nullableEnum(ListLayer.Marker.allCases.map(\.rawValue)),
                "markerColor": nullableString, "dividerColor": nullableString,
            ]),
            layer("progressBar", progressBarProperties),
        ]
    }

    static func layerShapes(mode: GenerationMode) -> [JSONValue] {
        var shapes = drawingShapes + plotShapes + controlShapes
        // Album art, app logos (from the device) and the user's own photo (ADR-027, ADR-029).
        shapes.append(layer("image", [
            "source": JSONSchema.string(
                pattern: "^(user_image|\\{\\{(media\\.artwork|media\\.appIcon|app\\.[A-Za-z][A-Za-z0-9_]*\\.icon)\\}\\})$"),
            "fit": nullableEnum(ImageLayer.Fit.allCases.map(\.rawValue)),
            "mask": nullableEnum(ImageLayer.Mask.allCases.map(\.rawValue)),
            "cornerRadius": nullableNumber,
            "filter": nullableEnum(ImageLayer.Filter.allCases.map(\.rawValue)),
        ]))
        return shapes
    }
}
