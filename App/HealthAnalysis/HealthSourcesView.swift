import HealthAnalysisCore
import SwiftUI

struct HealthSourcesView: View {
    let session: HealthAnalysisSession
    @State private var query = ""

    private var categories: [HealthSourceCategory] {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !search.isEmpty else { return session.healthSourceCategories }
        return session.healthSourceCategories.filter { category in
            category.name.localizedStandardContains(search)
                || category.measurements.contains { $0.localizedStandardContains(search) }
        }
    }

    var body: some View {
        List {
            AppleHealthCategorySections(items: categories, category: { category in
                HealthCatalog.current.families[category.id]?.category ?? .otherData
            }) { category, healthCategory in
                NavigationLink {
                    HealthSourcePicker(session: session, category: category)
                } label: {
                    HStack(spacing: 12) {
                        AppleHealthCategoryIcon(category: healthCategory)
                        Text(category.name)
                    }
                }
                .accessibilityIdentifier("health-source-category-\(category.id)")
            }
        }
        .overlay {
            if categories.isEmpty { ContentUnavailableView.search(text: query) }
        }
        .navigationTitle("Apple Health Sources")
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search categories")
    }
}

private struct HealthSourcePicker: View {
    let session: HealthAnalysisSession
    let category: HealthSourceCategory
    @State private var contributors: [HealthContributor] = []
    @State private var selection: HealthContributor?
    @State private var isLoading = true
    @State private var isRefreshing = false
    @State private var loadError: HealthReadFailure?
    @State private var saveError: HealthReadFailure?
    @State private var refreshStatus: PreparedHealthHistory.Status?

    var body: some View {
        Form {
            Section {
                if isLoading {
                    ProgressView("Finding sources…")
                } else if let loadError {
                    Text(loadError.sourcesMessage)
                    Button("Try Again") { Task { await load() } }
                } else if contributors.isEmpty {
                    Text("No readable sources")
                    Button("Check Again") { Task { await load() } }
                } else {
                    ForEach(contributors, content: contributorRow)
                }
            } header: {
                Text("Source")
            } footer: {
                Text("This source is used for the entire history. Days without readings stay missing.")
            }

            if isRefreshing {
                ProgressView("Refreshing history…")
            } else if let saveError {
                Text(saveError.sourcesMessage)
            } else if case .failed(let reason) = refreshStatus, let selection {
                Section {
                    Button("Retry History Refresh") { Task { await choose(selection) } }
                } footer: {
                    Text(reason.refreshMessage)
                }
            } else if refreshStatus == .empty {
                Text("No readable measurements returned.")
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle(category.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func contributorRow(_ contributor: HealthContributor) -> some View {
        let selected = contributor.id == selection?.id
        return Button {
            guard !selected else { return }
            Task { await choose(contributor) }
        } label: {
            HStack {
                Text(contributor.name)
                Spacer()
                if selected { Image(systemName: "checkmark").accessibilityHidden(true) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("health-contributor-\(contributor.id)")
        .disabled(isRefreshing)
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let options = try await session.healthSourceOptions(for: category.id)
            selection = options.selected
            contributors = options.contributors
            refreshStatus = options.lastRefreshStatus
            loadError = nil
        } catch {
            loadError = error as? HealthReadFailure ?? .queryFailed
        }
    }

    private func choose(_ contributor: HealthContributor) async {
        isRefreshing = true
        saveError = nil
        defer { isRefreshing = false }
        do {
            refreshStatus = try await session.selectHealthContributor(contributor.id, for: category.id)
            selection = contributor
        } catch {
            saveError = error as? HealthReadFailure ?? .queryFailed
        }
    }
}

private extension HealthReadFailure {
    var sourcesMessage: LocalizedStringKey {
        switch self {
        case .locked: "Unlock your iPhone to read Apple Health sources."
        case .unavailable: "This Apple Health source is unavailable."
        case .queryFailed: "Couldn’t read Apple Health sources."
        case .storageFailed: "Couldn’t save or open the Apple Health source choice."
        }
    }

    var refreshMessage: LocalizedStringKey {
        switch self {
        case .locked: "Source saved. Unlock your iPhone to refresh its history."
        case .unavailable, .queryFailed, .storageFailed: "Source saved. Its history couldn’t be refreshed."
        }
    }
}
