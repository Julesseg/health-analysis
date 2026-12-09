import HealthAnalysisCore
import SwiftUI

struct AnalysisBuilder: View {
    private enum PickerRole: String, Identifiable {
        case inputs = "Inputs"
        case output = "Output"

        var id: Self { self }
    }

    @Binding var session: HealthAnalysisSession
    let editing: SavedAnalysis?
    let onSave: (UUID) -> Void
    @State private var inputs: Set<AnalysisVariable.ID>
    @State private var output: AnalysisVariable.ID?
    @State private var timing: AnalysisTiming
    @State private var picker: PickerRole?
    @State private var phase: NumericAnalysisPhase?
    @State private var isRunning = false
    @State private var showingResult = false
    @State private var result: AnalysisPreview?

    init(session: Binding<HealthAnalysisSession>, editing: SavedAnalysis? = nil, onSave: @escaping (UUID) -> Void) {
        _session = session
        self.editing = editing
        self.onSave = onSave
        _inputs = State(initialValue: editing?.configuration.inputs ?? [])
        _timing = State(initialValue: editing?.configuration.timing ?? .ordered)
        _output = State(initialValue: editing?.configuration.output)
    }

    private var configuration: AnalysisConfiguration? {
        guard let output else { return nil }
        let question = AnalysisConfiguration(inputs: inputs, output: output)
        return question.supportsSameDay ? AnalysisConfiguration(inputs: inputs, output: output, timing: timing) : question
    }

    private var variables: [AnalysisVariable] { session.healthAnalysisVariables + session.customAnalysisVariables }
    private var inputVariables: [AnalysisVariable] { variables.filter { inputs.contains($0.id) } }
    private var outputVariable: AnalysisVariable? { variables.first { $0.id == output } }
    private var hasDistinctOutput: Bool { output.map { !inputs.contains($0) } ?? false }
    private var canRun: Bool { !isRunning && !inputs.isEmpty && inputVariables.count == inputs.count && outputVariable != nil && hasDistinctOutput }

    var body: some View {
        Form {
            Section {
                selectionButton(.inputs, value: inputVariables.map(\.name).joined(separator: ", "))
                if inputVariables.count < inputs.count {
                    Button("Remove unavailable inputs") {
                        inputs = Set(inputVariables.map(\.id))
                        result = nil
                    }
                    .disabled(isRunning)
                }
                selectionButton(.output, value: outputVariable?.name ?? (output == nil ? "" : "Unavailable"))
            } footer: {
                if output != nil && !hasDistinctOutput {
                    Text("Choose an Output that isn’t already an Input.")
                } else {
                    Text("You choose which Apple Health measurements to share. History is prepared on demand.")
                }
            }

            if configuration?.supportsSameDay == true {
                Picker("Compare days", selection: $timing) {
                    Text("Previous day").tag(AnalysisTiming.ordered)
                    Text("Same day").tag(AnalysisTiming.sameDay)
                }
                .pickerStyle(.segmented)
                .disabled(isRunning)
                .onChange(of: timing) { result = nil }
            }

            Button("Analyze", action: run)
                .disabled(!canRun)

            if let phase {
                AnalysisProgress(phase: phase)
                #if DEBUG
                if phase == .reading, let fixture = AnalysisHealthFixture.configured, fixture.holdsReadForProgress {
                    Button("Resume fixture read") { Task { await fixture.releaseInitialRead() } }
                        .accessibilityIdentifier("resume-fixture-read")
                }
                #endif
            }
        }
        .navigationTitle(editing == nil ? "New Analysis" : "Edit Analysis")
        .toolbar {
            if let configuration {
                SaveAnalysisButton(session: $session, editing: editing, configuration: configuration,
                                   preview: result, onSave: onSave)
                    .disabled(!canRun)
            }
        }
        .navigationDestination(isPresented: $showingResult) {
            if let result, let configuration {
                AnalysisResultPage(session: $session, configuration: configuration, preview: result,
                                   editing: editing, onRun: { self.result = $0 }, onSave: onSave)
            }
        }
        .sheet(item: $picker) { role in
            NavigationStack {
                AnalysisVariablePicker(
                    title: role.rawValue,
                    health: session.healthAnalysisVariables,
                    custom: session.customAnalysisVariables,
                    selection: selection(for: role),
                    allowsMultiple: role == .inputs
                )
            }
        }
    }

    private func selectionButton(_ role: PickerRole, value: String) -> some View {
        Button {
            picker = role
        } label: {
            LabeledContent(role.rawValue) {
                if value.isEmpty {
                    Text("None selected")
                } else {
                    Text(value)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("analysis-\(role.rawValue.lowercased())")
        .disabled(isRunning)
    }

    private func selection(for role: PickerRole) -> Binding<Set<AnalysisVariable.ID>> {
        Binding {
            switch role {
            case .inputs: inputs
            case .output: Set(output.map { [$0] } ?? [])
            }
        } set: { selection in
            switch role {
            case .inputs: inputs = selection
            case .output: output = selection.first
            }
            result = nil
        }
    }

    private func run() {
        guard canRun, let configuration else { return }
        let snapshot = session
        let previous = result?.run ?? (editing?.configuration == configuration ? editing?.lastRun : nil)
        let refresh = previous != nil
        isRunning = true
        Task {
            let attempt = await snapshot.runAnalysis(configuration, refresh: refresh) { phase = $0 }
            result = AnalysisPreview(attempt, previous: previous)
            phase = nil
            isRunning = false
            showingResult = true
        }
    }
}

private struct AnalysisVariablePicker: View {
    let title: String
    let health: [AnalysisVariable]
    let custom: [AnalysisVariable]
    @Binding var selection: Set<AnalysisVariable.ID>
    let allowsMultiple: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        List {
            let matchingHealth = AnalysisVariable.matching(query, in: health)
            let matchingCustom = AnalysisVariable.matching(query, in: custom)
            let selectedHealth = matchingHealth.filter { selection.contains($0.id) }
            let selectedCustom = matchingCustom.filter { selection.contains($0.id) }
            let availableHealth = matchingHealth.filter { !selection.contains($0.id) }
            let availableCustom = matchingCustom.filter { !selection.contains($0.id) }
            if matchingHealth.isEmpty && matchingCustom.isEmpty {
                ContentUnavailableView.search(text: query)
            }
            if !selectedHealth.isEmpty || !selectedCustom.isEmpty {
                Section("Selected") {
                    ForEach(selectedHealth) { variable in
                        variableRow(variable, category: healthCategory(for: variable))
                    }
                    ForEach(selectedCustom) { variable in
                        variableRow(variable)
                    }
                }
            }
            AppleHealthCategorySections(items: availableHealth, category: healthCategory) { variable, category in
                variableRow(variable, category: category)
            }
            if !availableCustom.isEmpty {
                Section("Log") {
                    ForEach(availableCustom) { variable in
                        variableRow(variable)
                    }
                }
            }
        }
        .navigationTitle(title)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search variables")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
    }

    private func healthCategory(for variable: AnalysisVariable) -> AppleHealthCategory {
        guard case .health(let identifier) = variable.id else { return .otherData }
        return HealthCatalog.current.categories[identifier] ?? .otherData
    }

    private func variableRow(_ variable: AnalysisVariable, category: AppleHealthCategory? = nil) -> some View {
        let selected = selection.contains(variable.id)
        return Button {
            if allowsMultiple {
                if selected { selection.remove(variable.id) } else { selection.insert(variable.id) }
            } else {
                selection = selected ? [] : [variable.id]
                dismiss()
            }
        } label: {
            HStack(spacing: 12) {
                if let category {
                    AppleHealthCategoryIcon(category: category)
                }
                VStack(alignment: .leading) {
                    Text(variable.name)
                    if let detail = variable.isClockTime ? String(localized: "Local time") : variable.unit {
                        Text(detail)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if selected { Image(systemName: "checkmark").accessibilityHidden(true) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(rowIdentifier(for: variable.id))
    }

    private func rowIdentifier(for id: AnalysisVariable.ID) -> String {
        switch id {
        case .health(let identifier): "health-variable-\(identifier)"
        case .log(let uuid): "log-variable-\(uuid)"
        }
    }
}
