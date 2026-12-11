public import PullwatchCore
import Foundation
import Synchronization

/// Het versierapport (`VersionReport`): één rij per repo in `version_repo`, de rest (registers,
/// adviezen, metadata, eigen packages) in de ene rij van `version_report`. Een repo opnieuw
/// checken schrijft die ene repo; het rapport van honderden repo's blijft staan.
public final class VersionReportStore: PersistentStore {
    private let database: Database
    private let mirrors = Mutex(Mirrors())

    init(database: Database) {
        self.database = database
    }

    public func load() throws -> VersionReport? {
        try mirrors.withLock { mirrors in
            let current = mirrors
            let result = try InternTable.$current.withValue(InternTable()) {
                try database.read { connection -> (report: VersionReport, mirrors: Mirrors)? in
                guard try connection.savedAt(.versions) != nil else { return nil }
                let decoder = JSONDecoder.store()
                let meta = try current.meta.loaded(connection, decoder: decoder)
                guard let first = meta.rows.first else { return nil }
                let repos = try current.repos.loaded(connection, decoder: decoder)
                let report = VersionReport(
                    checkedAt: first.checkedAt, repos: repos.rows, latestPackages: first.latestPackages,
                    advisories: first.advisories, advisoryMisses: first.advisoryMisses,
                    packageMetadata: first.packageMetadata, format: first.format,
                    publishedPackages: first.publishedPackages
                )
                return (report, Mirrors(repos: repos.mirror, meta: meta.mirror))
                }
            }
            guard let result else { return nil }
            mirrors = result.mirrors
            return result.report
        }
    }

    public func save(_ report: VersionReport) throws {
        try mirrors.withLock { mirrors in
            let current = mirrors
            mirrors = try database.write { connection in
                let encoder = JSONEncoder.store()
                let repos = try current.repos.synced(report.repos.map { (key: $0.id, row: $0) }, connection, encoder: encoder)
                let meta = try current.meta.synced([(key: Meta.key, row: Meta(report))], connection, encoder: encoder)
                try connection.markSaved(.versions)
                return Mirrors(repos: repos, meta: meta)
            }
        }
    }

    /// Alles van het rapport behalve de repo's.
    struct Meta: Equatable, Sendable {
        static let key = "report"

        let checkedAt: Date
        let format: Int
        let latestPackages: [String: PackageLatest]
        let advisories: [String: GitHubAdvisory]
        let advisoryMisses: [String: Date]
        let packageMetadata: [String: PackageMetadata]
        let publishedPackages: [AccountPackages]

        init(_ report: VersionReport) {
            checkedAt = report.checkedAt
            format = report.format
            latestPackages = report.latestPackages
            advisories = report.advisories
            advisoryMisses = report.advisoryMisses
            packageMetadata = report.packageMetadata
            publishedPackages = report.publishedPackages
        }

        init(
            checkedAt: Date, format: Int, latestPackages: [String: PackageLatest], advisories: [String: GitHubAdvisory],
            advisoryMisses: [String: Date], packageMetadata: [String: PackageMetadata], publishedPackages: [AccountPackages]
        ) {
            self.checkedAt = checkedAt
            self.format = format
            self.latestPackages = latestPackages
            self.advisories = advisories
            self.advisoryMisses = advisoryMisses
            self.packageMetadata = packageMetadata
            self.publishedPackages = publishedPackages
        }
    }

    private struct Mirrors: Sendable {
        // Oudste eerst: de volgorde van het rapport (ernst, dan naam).
        var repos: TableMirror<RepoVersions> = TableMirror(.codable(
            table: "version_repo", key: "id", order: .oldestFirst, derived: ["account_id", "repo"], json: "versions",
            values: { repo in [.text(repo.accountId.uuidString), .text(repo.repo)] }
        ))
        var meta: TableMirror<Meta> = TableMirror(TableLayout<Meta>(
            table: "version_report", key: "id", order: .none,
            columns: [
                "checked_at", "format", "latest_packages", "advisories", "advisory_misses", "package_metadata",
                "published_packages",
            ],
            values: { meta, encoder in
                [
                    .date(meta.checkedAt), .integer(Int64(meta.format)), try encoder.column(meta.latestPackages),
                    try encoder.column(meta.advisories), try encoder.column(meta.advisoryMisses),
                    try encoder.column(meta.packageMetadata), try encoder.column(meta.publishedPackages),
                ]
            },
            read: { row, decoder in
                Meta(
                    checkedAt: row.date(0), format: Int(row.int(1)),
                    latestPackages: try decoder.column([String: PackageLatest].self, row, 2),
                    advisories: try decoder.column([String: GitHubAdvisory].self, row, 3),
                    advisoryMisses: try decoder.column([String: Date].self, row, 4),
                    packageMetadata: try decoder.column([String: PackageMetadata].self, row, 5),
                    publishedPackages: try decoder.column([AccountPackages].self, row, 6)
                )
            }
        ))
    }
}
