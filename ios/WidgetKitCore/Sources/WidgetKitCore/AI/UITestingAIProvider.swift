import Foundation

/// Canned widget specs for UI tests (`-uiTestingStubAI`): no network, no key. Never used otherwise.
public struct UITestingAIProvider: AIProvider {
    public let kind = AIProviderKind.gemini

    /// The month calendar instead of the clock (App Store screenshots, M6).
    private let calendar: Bool

    public init(calendar: Bool = false) {
        self.calendar = calendar
    }

    public static let widgetName = "Stub Clock"

    public func complete(_ request: AIRequest, model: String, structured: Bool) async throws -> AIResponse {
        // A short pause so the generating state is visible.
        try await Task.sleep(nanoseconds: 300_000_000)
        let photo = request.userText.contains("\"source\": \"user_image\"")
        let spec = request.images.isEmpty ? Self.trackerSpec : photo ? Self.photoSpec : calendar ? Self.calendarSpec : Self.recreateSpec
        return AIResponse(text: spec, usage: AIUsage(inputTokens: 1500, outputTokens: 600),
                          model: "stub-model")
    }

    public func listModels() async throws -> [String] { ["stub-model"] }

    static let recreateSpec = """
    {"name":{"en":"\(widgetName)","ar":"ساعة تجريبية"},"family":"small","theme":"dark",\
    "palette":{"bg":"#101418","fg":"#F5F5F5","accent":"#FF5A36"},\
    "background":{"type":"solid","color":"@bg","colors":null,"angle":null,"outerColor":null},"fields":[],\
    "layers":[{"type":"text","value":{"en":"{{time.hh}}:{{time.mm}}","ar":"{{time.hh}}:{{time.mm}}"},\
    "font":{"family":"dot","size":44,"weight":"black"},"color":"@fg","align":"center","maxLines":1,"live":null,\
    "frame":{"x":12,"y":56,"w":146,"h":58},"opacity":null,"mirror":null},\
    {"type":"text","value":{"en":"{{date.EEEE}}","ar":"{{date.EEEE}}"},"font":{"family":"system","size":13,"weight":"semibold"},\
    "color":"@accent","align":"center","maxLines":1,"live":null,"frame":{"x":12,"y":122,"w":146,"h":18},"opacity":null,"mirror":null}]}
    """

    static let photoSpec = """
    {"name":{"en":"Stub Photo","ar":"صورة تجريبية"},"family":"small","theme":"light",\
    "palette":{"bg":"#FAF6F0","fg":"#1E1B18","accent":"#C8553D"},\
    "background":{"type":"solid","color":"@bg","colors":null,"angle":null,"outerColor":null},\
    "fields":[{"key":"photo","type":"image","label":{"en":"Photo","ar":"الصورة"},"default":null}],\
    "layers":[{"type":"image","source":"user_image","fit":"fill","mask":"roundedRect","cornerRadius":18,"filter":"none",\
    "frame":{"x":10,"y":10,"w":150,"h":116},"opacity":null,"mirror":null},\
    {"type":"text","value":{"en":"{{date.EEEE}}","ar":"{{date.EEEE}}"},"font":{"family":"system","size":13,"weight":"semibold"},\
    "color":"@fg","align":"leading","maxLines":1,"live":null,"frame":{"x":14,"y":136,"w":142,"h":18},"opacity":null,"mirror":true}]}
    """
}

extension UITestingAIProvider {
    /// A month calendar like the M5 device test, for the Create from image screenshot.
    static let calendarSpec = """
    {"name":{"en":"Month","ar":"الشهر"},"family":"small","theme":"light",\
    "palette":{"bg":"#CFE3F5","fg":"#1C1C1E","accent":"#E0443A"},\
    "background":{"type":"solid","color":"@bg","colors":null,"angle":null,"outerColor":null},"fields":[],\
    "layers":[{"type":"calendarMonth","font":{"family":"hand","size":12,"weight":null},"color":"@fg",\
    "titleFormat":"MMM","titleCase":"upper","titleFont":{"family":"hand","size":22,"weight":"bold"},"titleColor":null,\
    "titleAlign":"leading","weekdays":"narrow","weekdayFont":null,"weekdayColor":null,"weekStart":"monday",\
    "weekendDays":["sun"],"weekendColor":"@accent","todayStyle":"filled","todayColor":"@fg","todayTextColor":"#FFFFFF",\
    "otherDays":"hidden","frame":{"x":10,"y":8,"w":150,"h":154},"opacity":null,"mirror":true}]}
    """
}

extension UITestingAIProvider {
    /// A water counter: the answer to a widget described in words (ADR-061).
    static let trackerSpec = """
    {"specVersion":2,"name":{"en":"Stub Water","ar":"مياه تجريبية"},"family":"small","theme":"dark","card":{"shape":"roundedRect"},\
    "palette":{"bg":"#0B1E33","fg":"#F1F6FB","accent":"#5CC8FF"},"background":{"type":"solid","color":"@bg"},"fields":[],\
    "state":[{"key":"cups","min":0,"goal":8,"max":20,"reset":"daily"}],"layers":[\
    {"type":"stack","axis":"vertical","alignItems":"center","frame":{"x":14,"y":16,"w":142,"h":70},"children":[\
    {"type":"text","value":"{{state.cups}} / {{state.cups.goal}}","font":{"family":"system","size":30,"weight":"bold"},"color":"@fg","maxLines":1},\
    {"type":"text","value":{"en":"{{state.cups.remaining}} left","ar":"باقي {{state.cups.remaining}}"},"font":{"family":"system","size":14},"color":"@accent","maxLines":1}]},\
    {"type":"shape","kind":"roundedRect","cornerRadius":16,"fill":"#FFFFFF14","frame":{"x":16,"y":100,"w":64,"h":54}},\
    {"type":"icon","symbol":"minus","size":20,"color":"@fg","frame":{"x":38,"y":117,"w":20,"h":20}},\
    {"type":"button","action":"state.run","arg":"cups -= 1","label":{"en":"One cup less","ar":"نقّص كوب"},"frame":{"x":16,"y":100,"w":64,"h":54}},\
    {"type":"shape","kind":"roundedRect","cornerRadius":16,"fill":"#FFFFFF14","frame":{"x":90,"y":100,"w":64,"h":54}},\
    {"type":"icon","symbol":"plus","size":20,"color":"@fg","frame":{"x":112,"y":117,"w":20,"h":20}},\
    {"type":"button","action":"state.run","arg":"cups += 1","label":{"en":"One cup more","ar":"زوّد كوب"},"frame":{"x":90,"y":100,"w":64,"h":54}}]}
    """
}
