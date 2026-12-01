import HealthAnalysisCore
import SwiftUI

struct AnalysisBuilder: View {
    private enum PickerRole: String, Identifiable {
        case inputs = "Inputs"
        case output = "Output"

        var id: Self { self }
    }

    let session: HealthAnalysisSession
    @State private var inputs: Set<AnalysisVariable.ID> = []
    @State private var output: AnalysisVariable.ID?
    @State private var picker: PickerRole?
    @State private var isPreparing = false
    @State private var results: [PreparedHealthVariable]?

    private var variables: [AnalysisVariable] { session.healthAnalysisVariables + session.customAnalysisVariables }
    private var inputVariables: [AnalysisVariable] { variables.filter { inputs.contains($0.id) } }
    private var outputVariable: AnalysisVariable? { variables.first { $0.id == output } }

    var body: some View {
        Form {
            Section {
                selectionButton(.inputs, value: inputVariables.map(\.name).joined(separator: ", "))
                selectionButton(.output, value: outputVariable?.name ?? "")
            } footer: {
                Text("You choose which Apple Health measurements to share. History is prepared on demand.")
            }

            Button(results == nil ? "Analyze" : "Refresh history", action: prepare)
                .disabled(isPreparing || inputVariables.isEmpty || outputVariable == nil)

            if isPreparing {
                ProgressView("Preparing measurements…")
            }
            if let results {
                Section("Apple Health history") {
                    if results.isEmpty {
                        Text("This analysis uses tracking variables from the Log.")
                    }
                    ForEach(results) { result in
                        VStack(alignment: .leading) {
                            Text(result.variable.name)
                            Text(result.message)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text("Analysis results will be available in a later build.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("New Analysis")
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
        .disabled(isPreparing)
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
            results = nil
        }
    }

    private func prepare() {
        guard let outputVariable else { return }
        let selectedInputs = inputs
        let refresh = results != nil
        isPreparing = true
        results = nil
        Task {
            results = await session.prepareHealthHistory(
                inputs: selectedInputs, output: outputVariable.id, refresh: refresh
            )
            isPreparing = false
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
    @ScaledMetric(relativeTo: .body) private var iconWidth = 24.0

    var body: some View {
        List {
            let matchingHealth = AnalysisVariable.matching(query, in: health)
            let matchingCustom = AnalysisVariable.matching(query, in: custom)
            if matchingHealth.isEmpty && matchingCustom.isEmpty {
                ContentUnavailableView.search(text: query)
            }
            if !matchingHealth.isEmpty {
                Section("Apple Health") {
                    ForEach(matchingHealth, content: variableRow)
                }
            }
            if !matchingCustom.isEmpty {
                Section("Log") {
                    ForEach(matchingCustom, content: variableRow)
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

    private func variableRow(_ variable: AnalysisVariable) -> some View {
        let selected = selection.contains(variable.id)
        return Button {
            if allowsMultiple {
                if selected { selection.remove(variable.id) } else { selection.insert(variable.id) }
            } else {
                selection = [variable.id]
                dismiss()
            }
        } label: {
            HStack(spacing: 12) {
                if case .health(let identifier) = variable.id,
                   let icon = HealthCatalog.current.categories[identifier]?.icon {
                    Image(systemName: icon.symbol)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(icon.tint)
                        .frame(width: iconWidth)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading) {
                    Text(variable.name)
                    if let unit = variable.unit {
                        Text(unit)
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

private extension PreparedHealthVariable {
    var message: LocalizedStringKey {
        let count = measurements.count
        return switch status {
        case .failed(.locked):
            count > 0 ? "\(count) cached measurements. Unlock your iPhone to refresh." : "Unlock your iPhone and try again."
        case .failed(.unavailable):
            count > 0 ? "\(count) cached measurements. Apple Health is unavailable." : "Apple Health is unavailable."
        case .failed(.queryFailed):
            count > 0 ? "\(count) cached measurements. Refresh failed." : "Couldn’t read this measurement."
        case .failed(.storageFailed):
            count > 0 ? "\(count) cached measurements. Couldn’t save refreshed history." : "Couldn’t open or save this history."
        case .empty:
            count > 0 ? "\(count) cached measurements. No readable measurements returned." : "No readable measurements"
        case .available:
            "\(count) measurements ready"
        }
    }
}
