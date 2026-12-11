import Foundation
import PullwatchCore
import PullwatchTestSupport
import Testing
@testable import PullwatchStore

/// De JSON-bestanden van vóór de database gaan één keer over en verdwijnen daarna.
@Suite struct LegacyImporterTests {
    let directory = DataDirectory()

    private func write<Value: Codable & Sendable>(_ value: Value, _ name: String) throws {
        try JSONFileStore<Value>(url: directory.file(name), compact: true).save(value)
    }

    @Test func `Every JSON file is taken over and removed`() throws {
        let history = History.fixture(count: 3)
        var log = BranchLog()
        log.add([.fixture()])
        let seen = SeenStateStoreTests.fullState()
        let report = OtherStoresTests.report()
        var versionHistory = VersionHistory()
        versionHistory.append(report)
        try write(history, "history.json")
        try write(log, "branches.json")
        try write(seen, "seen.json")
        try write(report, "versions.json")
        try write(versionHistory, "version-history.json")

        let stores = DataStores.open(directory: directory.url)

        #expect(try stores.history.load() == history)
        #expect(try stores.branches.load() == log)
        #expect(try stores.seen.load() == seen)
        #expect(try stores.versions.load() == report)
        #expect(try stores.versionHistory.load() == versionHistory)
        #expect(directory.contents().filter { $0.hasSuffix(".json") }.isEmpty)
    }

    @Test func `Opening again does not import twice`() throws {
        try write(History.fixture(count: 2), "history.json")
        _ = DataStores.open(directory: directory.url)

        let stores = DataStores.open(directory: directory.url)

        #expect(try stores.history.load()?.items.count == 2)
    }

    @Test func `A JSON file newer than the database is taken over again`() throws {
        let stores = DataStores.open(directory: directory.url)
        try stores.history.save(History.fixture(count: 1))
        // Een oudere Pullwatch draaide daarna en schreef weer history.json.
        try write(History.fixture(count: 4), "history.json")
        try FileManager.default.setAttributes(
            [.modificationDate: Date() + 60], ofItemAtPath: directory.file("history.json").path(percentEncoded: false)
        )

        let reopened = DataStores.open(directory: directory.url)

        #expect(try reopened.history.load()?.items.count == 4)
        #expect(!directory.exists("history.json"))
        // Het verving rijen van de database: als de datum loog, is het terug te halen.
        #expect(directory.exists("history.json.bak"))
    }

    /// De schijf vol of geen rechten: de app draait met een database in het geheugen, leest de
    /// bestanden wel, en laat ze staan, anders zijn ze bij afsluiten weg.
    @Test func `Without a database on disk the JSON files stay`() throws {
        let history = History.fixture(count: 3)
        try write(history, "history.json")
        try write(SeenStateStoreTests.fullState(), "seen.json")
        // Op de plek van het bestand staat een map: SQLite kan het niet openen.
        try FileManager.default.createDirectory(at: directory.file(DataStores.fileName), withIntermediateDirectories: true)

        let stores = DataStores.open(directory: directory.url)

        #expect(stores.database.url == nil)
        #expect(try stores.history.load() == history)
        #expect(directory.exists("history.json"))
        #expect(directory.exists("seen.json"))
    }

    @Test func `A JSON file that cannot be read now stays for the next launch`() throws {
        try write(History.fixture(count: 2), "history.json")
        let path = directory.file("history.json").path(percentEncoded: false)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: path) }

        let stores = DataStores.open(directory: directory.url)

        #expect(try stores.history.load() == nil)
        #expect(directory.exists("history.json"))
        #expect(!directory.contents().contains { $0.contains(".corrupt-") })
    }

    @Test func `Two files moved aside in the same second do not collide`() {
        #expect(LegacyImporter.corruptSuffix() != LegacyImporter.corruptSuffix())
    }

    @Test func `An unreadable JSON file is moved aside and the store stays empty`() throws {
        try Data("{ kapot".utf8).write(to: directory.file("history.json"))

        let stores = DataStores.open(directory: directory.url)

        #expect(try stores.history.load() == nil)
        #expect(directory.contents().contains { $0.hasPrefix("history.json.corrupt-") })
    }

    @Test func `config.json is left alone`() throws {
        try write(AppConfig(), "config.json")

        _ = DataStores.open(directory: directory.url)

        #expect(directory.exists("config.json"))
    }

    @Test func `A corrupt database is moved aside and a new one is made`() throws {
        try Data(repeating: 0x41, count: 8192).write(to: directory.file(DataStores.fileName))

        let stores = DataStores.open(directory: directory.url)
        try stores.history.save(History.fixture(count: 1))

        #expect(stores.database.url != nil)
        #expect(directory.contents().contains { $0.hasPrefix("pullwatch.sqlite.corrupt-") })
        #expect(try DataStores.open(directory: directory.url).history.load()?.items.count == 1)
    }
}
