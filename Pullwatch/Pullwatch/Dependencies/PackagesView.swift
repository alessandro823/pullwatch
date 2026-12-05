import PullwatchCore
import SwiftUI

/// Versies per package over alle gevolgde repo's, in een tabel: per package de repo's die het
/// gebruiken als uitklapbare rijen; dubbelklik op een repo opent de pagina ervan.
struct PackagesView: View {
    @Environment(AccountsModel.self) private var accounts
    @Environment(VersionsModel.self) private var versions
    @Environment(AppRouter.self) private var router

    @State private var searchText = ""
    @State private var selection: PackageNode.ID?
    @State private var expansion = PackageSectionExpansion()
    /// Wat bij openen als gezien gemarkeerd werd; die rijen krijgen geen stip meer. Vastgelegd bij
    /// openen, zodat de stippen zichtbaar blijven zolang je kijkt.
    @State private var seenAtOpen: [String: String] = [:]
    @State private var sections: [PackageSection] = []
    /// Opengeklapte package- en repo-rijen.
    @State private var expandedRows: Set<PackageNode.ID> = []
    /// Of Sinds past; alleen dat, zodat de tabel niet bij elke pixel opnieuw tekent.
    @State private var showsSince = true

    private func isExpanded(_ node: PackageNode) -> Binding<Bool> {
        Binding(
            get: { expandedRows.contains(node.id) },
            set: { open in
                if open { expandedRows.insert(node.id) } else { expandedRows.remove(node.id) }
            }
        )
    }

    private struct Query: Equatable {
        let text: String
        let summaries: [PackageSummary]
        let seen: [String: String]
        let disabled: Set<DataSourceID>
    }

    private func recompute() {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        let found = versions.packageSummaries.filter { summary in
            query.isEmpty
                || summary.label.localizedCaseInsensitiveContains(query)
                || (summary.behind + summary.current + summary.transitiveOnly).contains { $0.repo.localizedCaseInsensitiveContains(query) }
        }
        sections = PackageSection.Kind.allCases.compactMap { kind in
            let summaries = found.filter { PackageSection.Kind($0) == kind }
            guard !summaries.isEmpty else { return nil }
            return PackageSection(kind: kind, packages: summaries.map { summary in
                PackageRow(
                    summary: summary,
                    isNew: summary.state == .updateAvailable && seenAtOpen[summary.id] != summary.latest,
                    // Een eigen package hangt niet aan het publieke register van zijn ecosysteem.
                    skippedSource: summary.state == .unchecked && summary.inHouse == nil
                        ? SourceOff.registry(ofPackage: summary.id, in: accounts.config.disabledSources) : nil
                )
            })
        }
        #if DEBUG
        if SnapshotCamera.expandsAll {
            for row in sections.flatMap(\.packages) {
                expandedRows.insert(PackageNode.package(row).id)
                for user in row.users { expandedRows.insert(PackageNode.user(user).id) }
            }
        }
        #endif
    }

    var body: some View {
        // Smal (het kleinste venster): Sinds valt weg en staat dan in de tooltip van de versie,
        // zodat de tabel zonder zijwaarts scrollen past.
        Table(of: PackageNode.self, selection: $selection) {
            TableColumn("Package") { node in
                PackageNameCell(node: node)
            }
            .width(min: 140, ideal: 180)
            TableColumn("Versie") { node in
                PackageVersionCell(node: node, showsSince: !showsSince)
            }
            .width(min: 70, ideal: 80)
            TableColumn("Status") { node in
                PackageUpdateCell(node: node)
            }
            .width(min: 140, ideal: 180)
            TableColumn("Stand") { node in
                PackageStatusCell(node: node)
            }
            .width(min: 110, ideal: 150)
            if showsSince {
                TableColumn("Sinds") { node in
                    if case .package(let row) = node, row.summary.state == .updateAvailable, let since = row.summary.since {
                        RelativeDateText(date: since)
                            .foregroundStyle(.secondary)
                            .help(Text("Sinds wanneer deze versie de nieuwste is"))
                    }
                }
                .width(min: 80, ideal: 100)
            }
        } rows: {
            ForEach(sections) { section in
                Section(isExpanded: $expansion[section.kind]) {
                    ForEach(section.packages) { row in
                        DisclosureTableRow(PackageNode.package(row), isExpanded: isExpanded(.package(row))) {
                            ForEach(row.users) { user in
                                // Meer installs (workspaces, versies): elk een eigen rij onder de repo.
                                if user.installs.count > 1 {
                                    DisclosureTableRow(PackageNode.user(user), isExpanded: isExpanded(.user(user))) {
                                        ForEach(user.installs) { install in
                                            TableRow(PackageNode.install(install))
                                        }
                                    }
                                } else {
                                    TableRow(PackageNode.user(user))
                                }
                            }
                        }
                    }
                } header: {
                    HStack(spacing: 4) {
                        Text(section.title)
                        Text(verbatim: "(\(section.packages.count))")
                    }
                }
            }
        }
        .contextMenu(forSelectionType: PackageNode.ID.self) { ids in
            if let repoId = PackageNode.repoId(in: ids) {
                Button("Open de pagina van deze repo") { router.showRepo(id: repoId) }
            }
        } primaryAction: { ids in
            if let repoId = PackageNode.repoId(in: ids) { router.showRepo(id: repoId) }
        }
        .overlay {
            if versions.versionReport == nil && versions.versionCheck != nil {
                // De voortgang staat in de balk onderin; hier alleen wat er gebeurt.
                ContentUnavailableView(
                    "Afhankelijkheden checken…",
                    systemImage: "shippingbox",
                    description: Text("Pullwatch leest de runtimes en packages van de repo's die je volgt.")
                )
            } else if versions.versionReport == nil {
                ContentUnavailableView(
                    "Nog niet gecheckt",
                    systemImage: "shippingbox",
                    description: Text("Zie welke runtimes en packages je repo's gebruiken en of er een nieuwere versie is.")
                )
            } else if sections.isEmpty {
                if searchText.trimmingCharacters(in: .whitespaces).isEmpty {
                    ContentUnavailableView(
                        "Geen packages gevonden",
                        systemImage: "shippingbox",
                        description: Text("Check opnieuw om ook de packages van je repo's op te halen.")
                    )
                } else {
                    ContentUnavailableView.search(text: searchText)
                }
            }
        }
        // Met of zonder Sinds een nieuwe tabel, zodat de kolommen opnieuw op hun ideale breedte beginnen.
        .id(showsSince)
        .onGeometryChange(for: Bool.self) { $0.size.width >= 760 } action: { showsSince = $0 }
        .searchable(text: $searchText, prompt: Text("Zoek op package of repo…"))
        .searchShortcut()
        .navigationTitle(Text("Afhankelijkheden"))
        .navigationSubtitle(CheckedSubtitle.text(versions.versionReport?.checkedAt))
        .toolbar {
            CheckAllToolbarItem()
        }
        .onAppear {
            seenAtOpen = versions.seenPackageVersions
            versions.markPackagesSeen()
        }
        .onChange(of: router.packagesSearch, initial: true) { _, search in
            guard let search else { return }
            searchText = search
            router.packagesSearch = nil
        }
        .onChange(of: versions.packageSummaries) {
            // Nieuwe packages terwijl je kijkt (na een check, of vlak na het opstarten: ze worden
            // op de achtergrond uitgerekend): wat nu nieuw is houdt zijn stip tot je terugkomt.
            versions.markPackagesSeen()
        }
        .onChange(
            of: Query(text: searchText, summaries: versions.packageSummaries, seen: seenAtOpen, disabled: accounts.config.disabledSources),
            initial: true
        ) {
            recompute()
        }
    }
}

private struct PackageNameCell: View {
    let node: PackageNode

    var body: some View {
        switch node {
        case .package(let row):
            HStack(spacing: 6) {
                Circle()
                    .fill(row.isNew ? Color.accentColor : .clear)
                    .frame(width: 6, height: 6)
                    .accessibilityLabel(Text("Nieuw"))
                    .accessibilityHidden(!row.isNew)
                Text(verbatim: row.summary.label).fontWeight(.semibold).lineLimit(1)
                Text(verbatim: row.summary.kind).font(.caption).foregroundStyle(.secondary)
                if let inHouse = row.summary.inHouse {
                    InHouseBadge(inHouse: inHouse)
                }
            }
            .help(InHouseBadge.alsoPublishedHelp(row.summary.alsoPublishedBy))
        case .user(let row):
            Text(verbatim: row.user.repo)
                .lineLimit(1)
                .help(Text("Dubbelklik om de pagina van deze repo te openen"))
        case .install(let row):
            Label(Workspace.name(row.install.workspace), systemImage: "folder")
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .help(Text(verbatim: row.install.source))
        }
    }
}

private struct PackageVersionCell: View {
    let node: PackageNode
    /// Sinds wanneer de versie de nieuwste is in de tooltip, als de kolom Sinds er niet staat.
    var showsSince = false

    var body: some View {
        switch node {
        case .package(let row):
            Text(verbatim: row.summary.latest ?? "").monospacedDigit()
                .foregroundStyle(row.summary.state == .updateAvailable ? .green : .secondary)
                // De tooltip komt pas als de muis op de cel staat, en dan tekent de cel opnieuw.
                .help(showsSince && row.summary.state == .updateAvailable
                      ? row.summary.since.map { Text("Nieuwste sinds \($0.formatted(.relative(presentation: .named)))", comment: "Relatieve datum") } ?? Text(verbatim: "")
                      : Text(verbatim: ""))
        case .user(let row):
            VersionLabel(version: row.user.version, standing: row.standing)
        case .install(let row):
            VersionLabel(
                version: row.install.version,
                standing: row.install.scope == .transitive ? .transitiveOnly
                    : row.isBehind ? .behind : row.latest == nil ? .unchecked : .current
            )
        }
    }
}

/// Een versie met een teken voor achter, actueel of alleen transitief.
private struct VersionLabel: View {
    let version: String
    let standing: PackageUserRow.Standing

    var body: some View {
        Label {
            Text(verbatim: version).monospacedDigit()
        } icon: {
            switch standing {
            case .behind: Image(systemName: "arrow.down.circle").foregroundStyle(.orange)
            case .current: Image(systemName: "checkmark.circle").foregroundStyle(.green)
            case .transitiveOnly: Image(systemName: "arrow.triangle.branch").foregroundStyle(.secondary)
            case .unchecked: Image(systemName: "questionmark.circle").foregroundStyle(.secondary)
            }
        }
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: Text {
        switch standing {
        case .behind: Text("\(version), loopt achter")
        case .current: Text("\(version), actueel")
        case .transitiveOnly: Text("\(version), alleen transitief")
        case .unchecked: Text("\(version), niet gecontroleerd")
        }
    }
}

private struct PackageStatusCell: View {
    let node: PackageNode

    var body: some View {
        switch node {
        case .package(let row):
            switch row.summary.state {
            case .updateAvailable:
                Text("\(row.summary.behind.count) repo's lopen achter").foregroundStyle(.orange)
            case .current:
                Text("gebruikt in \(row.summary.current.count) repo's").foregroundStyle(.secondary)
            case .unchecked where row.summary.isTransitiveOnly:
                Text("Alleen via andere packages")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help(Text("Geen repo vraagt dit package zelf; het staat hier om een kwetsbaarheid. Pullwatch zoekt de nieuwste versie alleen op voor packages die een repo zelf vraagt."))
            case .unchecked:
                if let inHouse = row.summary.inHouse, let text = SourceOff.inHouseNotChecked(inHouse) {
                    Text(verbatim: text).foregroundStyle(.secondary).lineLimit(1)
                        .help(Text(verbatim: SourceOff.inHouseHelp(inHouse) ?? text))
                } else if let source = row.skippedSource {
                    Text(verbatim: SourceOff.versionNotChecked(source)).foregroundStyle(.secondary).lineLimit(1)
                        .help(Text(verbatim: SourceOff.versionNotChecked(source)))
                } else {
                    Text("Nieuwste versie niet op te halen").foregroundStyle(.secondary)
                }
            }
        case .user(let row) where row.standing == .transitiveOnly && row.user.installs.count != 1:
            Text("Alleen transitief")
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .help(Text("Deze repo vraagt het package niet zelf; het komt binnen via andere packages"))
        case .user(let row):
            if row.user.installs.count > 1 {
                // Meer versies: hoeveel; één versie op meer plekken: welke workspaces.
                Group {
                    if row.user.versions.count > 1 {
                        Text("\(row.user.versions.count) versies", comment: "Aantal verschillende versies van een package in deze repo")
                            .foregroundStyle(.orange)
                    } else {
                        Text(verbatim: row.user.installs.map { Workspace.name($0.workspace) }
                            .reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
                            .joined(separator: ", "))
                        .foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1)
            } else if let install = row.user.installs.first {
                ProvenanceCell(install: install, showsWorkspace: !install.workspace.isEmpty)
            } else {
                Text(verbatim: row.user.sources.joined(separator: ", "))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .help(row.user.sources.joined(separator: "\n"))
            }
        case .install(let row):
            ProvenanceCell(install: row.install, showsWorkspace: false)
        }
    }
}

/// "Direct", "via express → body-parser" (voorgelezen als "via express, dan body-parser"), met
/// de workspace en "Dev" erbij.
private struct ProvenanceCell: View {
    let install: PackageInstall
    let showsWorkspace: Bool

    var body: some View {
        InstallLine(
            workspace: showsWorkspace ? install.workspace : nil,
            scope: install.scope,
            via: install.via,
            isDev: install.kind == .dev,
            font: .body
        )
        .help(Text(verbatim: install.source))
    }
}

/// Wat je met de nieuwste versie kunt: per package wat in een repo het meest mogelijk is, per repo
/// en per install zijn eigen status, met de reden in de tooltip en voor VoiceOver.
private struct PackageUpdateCell: View {
    let node: PackageNode

    var body: some View {
        switch node {
        case .package(let row):
            if row.summary.state != .unchecked, let status = row.leadingStatus {
                UpdateStatusLabel(status: status)
            }
        case .user(let row):
            if row.latest != nil {
                UpdateStatusLabel(status: UpdateStatus(user: row.user, latest: row.latest))
            }
        case .install(let row):
            if row.latest != nil, let update = row.update {
                UpdateStatusLabel(status: UpdateStatus(update))
            }
        }
    }
}
