import SwiftUI
import WidgetKitCore

/// What the widget remembers (ADR-062): its variables with their goals and when they start over, adding one more, putting
/// back one that was taken out, and trying the buttons on the preview without touching the saved days.
struct VariablesSection: View {
    @Bindable var model: EditorModel
    /// "One more like …": the row it is made from.
    @State private var copying: StateVariable?
    @State private var newName = ""
    @State private var noRoom = false
    private let language = RenderContext.preferredLanguage

    private var variables: [StateVariable] { model.design.spec.state ?? [] }
    private var list: [String] { StateEditing.list(in: model.design.spec) ?? [] }

    var body: some View {
        Section {
            ForEach(variables, id: \.key) { variable in
                NavigationLink {
                    VariableDetailView(model: model, key: variable.key)
                } label: {
                    row(variable)
                }
                .accessibilityIdentifier("ax.editor.var.\(variable.key)")
            }
            addMenu
            if !variables.isEmpty { trial }
        } header: {
            Text("editor.var.title")
        } footer: {
            Text(model.isTrying ? LocalizedStringKey("editor.try.footer") : "editor.var.footer")
        }
        .alert("editor.var.another.title", isPresented: Binding(get: { copying != nil }, set: { if !$0 { copying = nil } })) {
            TextField("editor.var.another.name", text: $newName)
            Button("editor.var.add") { addAnother() }
            Button("common.cancel", role: .cancel) {}
        }
        .alert("editor.var.noRoom", isPresented: $noRoom) {
            Button("common.ok", role: .cancel) {}
        } message: {
            Text("editor.var.noRoom.message")
        }
        if let shelf = model.design.shelf, !shelf.isEmpty {
            Section {
                ForEach(shelf, id: \.variable.key) { item in
                    Button {
                        if !model.restore(item.variable.key) { noRoom = true }
                    } label: {
                        LabeledContent {
                            Text("editor.var.restore")
                        } label: {
                            Text(verbatim: item.name.resolved(language: language)).foregroundStyle(.primary)
                        }
                    }
                    .accessibilityIdentifier("ax.editor.var.restore.\(item.variable.key)")
                }
            } header: {
                Text("editor.var.shelf")
            } footer: {
                Text("editor.var.shelf.footer")
            }
        }
    }

    private func row(_ variable: StateVariable) -> some View {
        HStack(spacing: 12) {
            Image(systemName: Self.symbol(variable)).foregroundStyle(Color.accentColor).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: model.variableName(variable.key))
                Text(Self.kindTitle(variable)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if variable.kind == .number || variable.kind == .timer, let goal = variable.goal {
                Text(verbatim: goal.formatted()).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var addMenu: some View {
        Menu {
            if let key = list.last, let variable = variables.first(where: { $0.key == key }) {
                Button {
                    newName = ""
                    copying = variable
                } label: {
                    Label { Text("editor.var.another \(model.variableName(key))") } icon: { Image(systemName: "plus.square.on.square") }
                }
            }
            ForEach(StateVariable.Kind.allCases, id: \.self) { kind in
                Button {
                    model.addVariable(kind)
                } label: {
                    Label(Self.title(kind), systemImage: Self.symbol(kind))
                }
            }
        } label: {
            Label("editor.var.add", systemImage: "plus.circle.fill")
        }
        .accessibilityIdentifier("ax.editor.var.add")
    }

    @ViewBuilder private var trial: some View {
        if model.isTrying {
            Button { model.tryNextDay() } label: { Label("editor.try.nextDay", systemImage: "sunrise") }
                .accessibilityIdentifier("ax.editor.try.nextDay")
            Button { model.endTrial() } label: { Label("editor.try.end", systemImage: "stop.circle") }
                .accessibilityIdentifier("ax.editor.try.end")
        } else {
            Button { model.startTrial() } label: { Label("editor.try.start", systemImage: "hand.tap") }
                .accessibilityIdentifier("ax.editor.try.start")
        }
    }

    private func addAnother() {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let copying, !name.isEmpty else { return }
        if !model.addVariable(like: copying.key, named: name) { noRoom = true }
        self.copying = nil
    }

    static func title(_ kind: StateVariable.Kind) -> LocalizedStringKey {
        switch kind {
        case .number: "editor.var.kind.number"
        case .flag: "editor.var.kind.flag"
        case .choice: "editor.var.kind.choice"
        case .timer: "editor.var.kind.timer"
        case .date: "editor.var.kind.date"
        }
    }

    static func kindTitle(_ variable: StateVariable) -> LocalizedStringKey {
        variable.formula == nil ? title(variable.kind) : "editor.var.kind.formula"
    }

    static func symbol(_ kind: StateVariable.Kind) -> String {
        switch kind {
        case .number: "number"
        case .flag: "checkmark.circle"
        case .choice: "list.bullet"
        case .timer: "timer"
        case .date: "calendar"
        }
    }

    static func symbol(_ variable: StateVariable) -> String { variable.formula == nil ? symbol(variable.kind) : "function" }
}

/// One variable: its name, goal, limits, names of a choice, formula, when it starts over, where it is used, and its place
/// in the widget's list.
struct VariableDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var model: EditorModel
    let key: String
    @State private var confirmingRemoval = false
    private let language = RenderContext.preferredLanguage

    private var index: Int? { model.design.spec.state?.firstIndex { $0.key == key } }

    var body: some View {
        Form {
            if let index, let variable = model.design.spec.state?[index] {
                nameSection
                if variable.formula != nil {
                    formulaSection(index)
                } else {
                    valueSection(variable, index)
                    if variable.kind == .choice { optionsSection(variable, index) }
                    if variable.kind == .number || variable.kind == .flag { resetSection(variable, index) }
                }
                usesSection
                placeSection
                Section {
                    Button(role: .destructive) { confirmingRemoval = true } label: { Label("editor.var.remove", systemImage: "trash") }
                        .accessibilityIdentifier("ax.editor.var.remove")
                }
            }
        }
        .navigationTitle(Text(verbatim: model.variableName(key)))
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("editor.var.remove.title", isPresented: $confirmingRemoval, titleVisibility: .visible) {
            Button("editor.var.remove", role: .destructive) {
                model.removeVariable(key)
                dismiss()
            }
        } message: {
            Text("editor.var.remove.message")
        }
    }

    /// The text field beside its button, so a habit is renamed where it is set up. Its days stay.
    @ViewBuilder private var nameSection: some View {
        if let field = model.nameField(of: key) {
            Section("editor.var.name") { FieldEditor(field: field, model: model) }
        }
    }

    private func edit(_ index: Int, _ change: (inout StateVariable) -> Void) {
        guard var variable = model.design.spec.state?[index] else { return }
        change(&variable)
        model.design.spec.state?[index] = variable
    }

    private func formulaSection(_ index: Int) -> some View {
        Section {
            TextField("editor.var.formula", text: Binding(get: { model.design.spec.state?[index].formula ?? "" }, set: { text in edit(index) { $0.formula = text } }), axis: .vertical)
                .font(.body.monospaced())
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .environment(\.layoutDirection, .leftToRight)
                .accessibilityIdentifier("ax.editor.var.formula")
            ForEach(Array(StateMath.problems(model.design.spec.state ?? []).filter { $0.index == index }.enumerated()), id: \.offset) { _, problem in
                Label { Text(verbatim: problem.message) } icon: { Image(systemName: "exclamationmark.triangle.fill") }
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        } header: {
            Text("editor.var.formula")
        } footer: {
            Text("editor.var.formula.footer")
        }
    }

    @ViewBuilder private func valueSection(_ variable: StateVariable, _ index: Int) -> some View {
        switch variable.kind {
        case .number:
            Section {
                number("editor.var.goal", variable.goal, id: "ax.editor.var.goal") { value in edit(index) { $0.goal = value.flatMap { $0 > 0 ? $0 : nil } } }
                number("editor.var.min", variable.min) { value in edit(index) { $0.min = value } }
                number("editor.var.max", variable.max) { value in edit(index) { $0.max = value } }
                number("editor.var.initial", variable.initial) { value in edit(index) { $0.initial = value ?? 0 } }
            } footer: {
                Text("editor.var.goal.footer")
            }
        case .timer:
            Section {
                Stepper(value: Binding(get: { max((variable.goal ?? 60) / 60, 1) }, set: { minutes in edit(index) { $0.goal = minutes * 60 } }), in: 1...600) {
                    Text("editor.var.minutes \(Int((variable.goal ?? 60) / 60))")
                }
                .accessibilityIdentifier("ax.editor.var.minutes")
            }
        case .flag, .choice, .date:
            EmptyView()
        }
    }

    private func number(_ title: LocalizedStringKey, _ value: Double?, id: String = "", _ set: @escaping (Double?) -> Void) -> some View {
        LabeledContent {
            NumberField(title: title, value: value, set: set)
                .frame(maxWidth: 110)
                .accessibilityIdentifier(id)
        } label: {
            Text(title)
        }
    }

    private func optionsSection(_ variable: StateVariable, _ index: Int) -> some View {
        Section("editor.var.options") {
            ForEach(Array((variable.options ?? []).enumerated()), id: \.offset) { position, option in
                HStack {
                    TextField(text: optionText(option, index, position, "ar")) { Text("editor.arabic") }.multilineTextAlignment(.trailing)
                    TextField(text: optionText(option, index, position, "en")) { Text("editor.english") }
                    if (variable.options?.count ?? 0) > 2 {
                        Button(role: .destructive) { edit(index) { $0.options?.remove(at: position) } } label: { Image(systemName: "minus.circle.fill") }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(Text("editor.var.option.remove"))
                    }
                }
            }
            if (variable.options?.count ?? 0) < 12 {
                Button { edit(index) { $0.options?.append(.localized(en: "New", ar: "جديد")) } } label: { Label("editor.var.option.add", systemImage: "plus") }
            }
        }
    }

    private func optionText(_ option: LocalizedText, _ index: Int, _ position: Int, _ code: String) -> Binding<String> {
        Binding(get: { option.resolved(language: code) }, set: { text in
            edit(index) { variable in
                guard variable.options?.indices.contains(position) == true else { return }
                variable.options?[position] = .localized(en: code == "en" ? text : option.resolved(language: "en"), ar: code == "ar" ? text : option.resolved(language: "ar"))
            }
        })
    }

    private func resetSection(_ variable: StateVariable, _ index: Int) -> some View {
        Section {
            Picker("editor.var.reset", selection: Binding(get: { variable.reset }, set: { reset in
                edit(index) {
                    $0.reset = reset
                    $0.every = reset == .custom ? $0.every ?? 2 : nil
                }
            })) {
                Text("editor.var.reset.never").tag(StateVariable.Reset.never)
                Text("editor.var.reset.daily").tag(StateVariable.Reset.daily)
                Text("editor.var.reset.weekly").tag(StateVariable.Reset.weekly)
                Text("editor.var.reset.monthly").tag(StateVariable.Reset.monthly)
                Text("editor.var.reset.custom").tag(StateVariable.Reset.custom)
            }
            .accessibilityIdentifier("ax.editor.var.reset")
            if variable.reset == .custom {
                Stepper(value: Binding(get: { variable.every ?? 2 }, set: { days in edit(index) { $0.every = days } }), in: 1...366) {
                    Text("editor.var.every \(variable.every ?? 2)")
                }
            }
            if variable.reset == .weekly || variable.reset == .daily {
                Picker("editor.var.weekStart", selection: Binding(get: { variable.weekStart ?? .monday }, set: { start in edit(index) { $0.weekStart = start == .monday ? nil : start } })) {
                    Text("editor.var.weekStart.saturday").tag(StateVariable.WeekStart.saturday)
                    Text("editor.var.weekStart.sunday").tag(StateVariable.WeekStart.sunday)
                    Text("editor.var.weekStart.monday").tag(StateVariable.WeekStart.monday)
                }
            }
        } footer: {
            if model.lostHistory.contains(key) {
                Label("editor.var.reset.warning", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            } else {
                Text("editor.var.reset.footer")
            }
        }
    }

    /// Every layer and calculation that reads or changes it, in the size being edited.
    private var usesSection: some View {
        let uses = StateEditing.uses(of: key, in: model.design.spec)
        let layers = uses.compactMap { use -> Int? in if case .layer(model.editingSize, let index) = use { index } else { nil } }
        let formulas = uses.compactMap { use -> String? in if case .formula(let other) = use { other } else { nil } }
        return Section {
            if layers.isEmpty, formulas.isEmpty { Text("editor.var.uses.none").font(.footnote).foregroundStyle(.secondary) }
            ForEach(layers, id: \.self) { index in
                NavigationLink {
                    LayerDetailView(model: model, path: [index])
                } label: {
                    LayerRow(layer: model.design.spec.layers[index], language: language, overlaps: false)
                }
            }
            ForEach(formulas, id: \.self) { other in
                Label { Text(verbatim: model.variableName(other)) } icon: { Image(systemName: "function") }
            }
        } header: {
            Text("editor.var.uses")
        }
    }

    /// Up and down in the widget's list; its key, and so its days, go with it.
    @ViewBuilder private var placeSection: some View {
        if let list = StateEditing.list(in: model.design.spec), let place = list.firstIndex(of: key) {
            Section("editor.var.place") {
                Button { model.swapVariables(key, list[place - 1]) } label: { Label("editor.var.up", systemImage: "arrow.up") }
                    .disabled(place == 0)
                    .accessibilityIdentifier("ax.editor.var.up")
                Button { model.swapVariables(key, list[place + 1]) } label: { Label("editor.var.down", systemImage: "arrow.down") }
                    .disabled(place == list.count - 1)
                    .accessibilityIdentifier("ax.editor.var.down")
            }
        }
    }
}

/// The widget's buttons that change its variables: what each does, when it shows and what VoiceOver says.
struct StateTapsSection: View {
    @Bindable var model: EditorModel

    private var buttons: [Int] {
        model.design.spec.layers.indices.filter { index in
            if case .button(let button) = model.design.spec.layers[index].content { button.action.rawValue == "state.run" } else { false }
        }
    }

    var body: some View {
        if !buttons.isEmpty {
            Section("editor.tap.title") {
                ForEach(buttons, id: \.self) { index in
                    NavigationLink {
                        StateTapDetailView(model: model, index: index)
                    } label: {
                        Text(verbatim: model.tapTitle(index))
                    }
                    .accessibilityIdentifier("ax.editor.tap.\(index)")
                }
            }
        }
    }
}

struct StateTapDetailView: View {
    @Bindable var model: EditorModel
    let index: Int

    private var layer: Layer? { model.design.spec.layers.indices.contains(index) ? model.design.spec.layers[index] : nil }
    private var button: ButtonLayer? { if case .button(let button)? = layer?.content { button } else { nil } }
    private var variables: [StateVariable] { model.design.spec.state ?? [] }

    private func edit(_ change: (inout ButtonLayer) -> Void) {
        guard var changed = button else { return }
        change(&changed)
        model.design.spec.layers[index].content = .button(changed)
    }

    private func label(_ code: String) -> Binding<String> {
        Binding(get: { button?.label?.resolved(language: code) ?? "" }, set: { text in
            edit { changed in
                let en = code == "en" ? text : changed.label?.resolved(language: "en") ?? ""
                let ar = code == "ar" ? text : changed.label?.resolved(language: "ar") ?? ""
                changed.label = en.isEmpty && ar.isEmpty ? nil : .localized(en: en, ar: ar)
            }
        })
    }

    /// What is wrong with the command, in the words the checks use.
    private var problems: [String] {
        guard let run = button?.arg, let program = StateProgram(run) else { return [String(localized: "editor.tap.invalid")] }
        return program.problems(variables)
    }

    var body: some View {
        Form {
            Section {
                Menu {
                    ForEach(variables.filter { $0.formula == nil }, id: \.key) { variable in
                        Section(model.variableName(variable.key)) {
                            ForEach(StateEditing.commands(for: variable), id: \.self) { command in
                                Button { edit { $0.arg = command } } label: { Text(verbatim: command) }
                            }
                        }
                    }
                    Button { edit { $0.arg = "undo" } } label: { Text("editor.tap.undo") }
                } label: {
                    Label("editor.tap.pick", systemImage: "list.bullet")
                }
                .accessibilityIdentifier("ax.editor.tap.pick")
                code("editor.tap.command", Binding(get: { button?.arg ?? "" }, set: { text in edit { $0.arg = text } }))
                    .accessibilityIdentifier("ax.editor.tap.command")
                ForEach(problems, id: \.self) { problem in
                    Label { Text(verbatim: problem) } icon: { Image(systemName: "exclamationmark.triangle.fill") }
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            } header: {
                Text("editor.tap.command")
            } footer: {
                Text("editor.tap.command.footer")
            }
            Section {
                code("editor.tap.when", Binding(get: { layer?.when ?? "" }, set: { text in
                    guard layer != nil else { return }
                    model.design.spec.layers[index].when = text.isEmpty ? nil : text
                }))
                .accessibilityIdentifier("ax.editor.tap.when")
            } header: {
                Text("editor.tap.when")
            } footer: {
                Text("editor.tap.when.footer")
            }
            Section {
                TextField(text: label("ar")) { Text("editor.arabic") }.multilineTextAlignment(.trailing)
                TextField(text: label("en")) { Text("editor.english") }
            } header: {
                Text("editor.tap.label")
            } footer: {
                Text("editor.tap.label.footer")
            }
        }
        .navigationTitle("editor.tap.title")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func code(_ title: LocalizedStringKey, _ text: Binding<String>) -> some View {
        TextField(title, text: text)
            .font(.body.monospaced())
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .environment(\.layoutDirection, .leftToRight)
    }
}

/// A number that is written freely and applied while it reads as one; empty clears it. Anything else changes nothing and goes when the
/// field is left: a formatted field took a goal away for one letter in it.
private struct NumberField: View {
    let title: LocalizedStringKey
    let value: Double?
    let set: (Double?) -> Void
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(title, text: $text)
            .keyboardType(.numbersAndPunctuation)
            .multilineTextAlignment(.trailing)
            .focused($isFocused)
            .onAppear { text = TypedNumber.text(value) }
            .onChange(of: text) { _, typed in
                guard isFocused else { return }
                if typed.trimmingCharacters(in: .whitespaces).isEmpty { set(nil) } else if let number = TypedNumber.read(typed) { set(number) }
            }
            // An undo changes the value from outside.
            .onChange(of: value) { _, new in if !isFocused { text = TypedNumber.text(new) } }
            .onChange(of: isFocused) { _, focused in if !focused { text = TypedNumber.text(value) } }
    }
}
