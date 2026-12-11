import Foundation
import PullwatchCore
import PullwatchTestSupport
@testable import PullwatchStore

/// Een lege datamap per test, weg na afloop.
final class DataDirectory {
    let url = FileManager.default.temporaryDirectory.appending(path: "pullwatch-store-\(UUID().uuidString)")

    init() {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }

    func file(_ name: String) -> URL {
        url.appending(path: name)
    }

    func exists(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: file(name).path(percentEncoded: false))
    }

    func contents() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: url.path(percentEncoded: false)))?.sorted() ?? []
    }
}

extension Database {
    /// Het aantal rijen dat de verbinding tot nu toe schreef.
    var totalChanges: Int {
        get throws { try read { $0.totalChanges } }
    }

    func count(_ table: String) throws -> Int {
        try read { Int(try $0.scalar("SELECT count(*) FROM \(table)") ?? 0) }
    }
}

extension History {
    /// Pull requests 1 tot en met `count`, nieuwste (hoogste nummer) eerst, ongelezen.
    static func fixture(count: Int) -> History {
        var history = History()
        for number in 1...count {
            history.add(
                pullRequests: [.fixture(number: number, createdAt: .testStart + Double(number))], tags: [],
                at: .testStart + Double(number)
            )
        }
        return history
    }
}
