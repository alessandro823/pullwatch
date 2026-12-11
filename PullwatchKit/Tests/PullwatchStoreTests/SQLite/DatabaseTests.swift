import Foundation
import Testing
@testable import PullwatchStore

@Suite struct DatabaseTests {
    @Test func `A new database gets the current schema`() throws {
        let database = try Database.inMemory()

        #expect(try database.read { try $0.userVersion } == Schema.currentVersion)
        #expect(try database.count("history_item") == 0)
    }

    @Test func `Opening an existing file again changes nothing`() throws {
        let directory = DataDirectory()
        let url = directory.file("pullwatch.sqlite")
        let first = try Database(url: url)
        try first.write { try $0.markSaved(.history) }

        let second = try Database(url: url)

        #expect(try second.read { try $0.userVersion } == Schema.currentVersion)
        #expect(try second.read { try $0.savedAt(.history) } != nil)
    }

    @Test func `The file is in WAL mode`() throws {
        let directory = DataDirectory()
        let database = try Database(url: directory.file("pullwatch.sqlite"))

        let mode = try database.read { connection in
            var mode = ""
            try connection.query("PRAGMA journal_mode") { mode = $0.string(0) }
            return mode
        }
        #expect(mode == "wal")
    }

    @Test func `A failed write leaves nothing behind`() throws {
        let database = try Database.inMemory()

        #expect(throws: SQLiteError.self) {
            try database.write { connection in
                try connection.markSaved(.history)
                try connection.run("INSERT INTO no_such_table VALUES (1)")
            }
        }
        #expect(try database.read { try $0.savedAt(.history) } == nil)
    }

    @Test func `A query inside its own rows does not reset the outer one`() throws {
        let database = try Database.inMemory()
        try database.write { connection in
            for name in [StoreName.history, .seen, .branches] { try connection.markSaved(name) }
        }

        let pairs = try database.read { connection in
            var pairs: [String] = []
            let sql = "SELECT name FROM saved_value ORDER BY name"
            try connection.query(sql) { outer in
                let name = outer.string(0)
                try connection.query(sql) { inner in pairs.append(name + inner.string(0)) }
            }
            return pairs
        }

        #expect(pairs.count == 9)
    }

    @Test func `A file that is no database counts as corruption`() throws {
        let directory = DataDirectory()
        let url = directory.file("pullwatch.sqlite")
        try Data(repeating: 0x41, count: 8192).write(to: url)

        let error = try #require(throws: SQLiteError.self) { try Database(url: url) }

        #expect(error.isCorruption)
    }
}
