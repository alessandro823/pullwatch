import Foundation
import PullwatchTestSupport
import Testing
@testable import PullwatchCore

/// Gelijke strings delen hun opslag zolang een `Interner` loopt; daarbuiten verandert er niets,
/// en wat zo geladen is blijft gelijk aan wat bewaard werd.
@Suite struct InternerTests {
    let url = FileManager.default.temporaryDirectory
        .appending(path: "interner-\(UUID().uuidString)").appending(path: "value.json")

    /// Het adres van de bytes van een string: gelijk als twee strings dezelfde opslag delen.
    private func storage(_ value: String) -> UInt {
        var value = value
        return value.withUTF8 { UInt(bitPattern: $0.baseAddress) }
    }

    /// Een lange string met een eigen opslag, ook als hij gelijk is aan een andere.
    private func fresh(_ text: String = "organisation/repository-with-a-long-name") -> String {
        String(decoding: Array(text.utf8), as: UTF8.self)
    }

    @Test func `Equal long strings share one storage inside a table`() {
        let first = fresh()
        let second = fresh()
        #expect(storage(first) != storage(second))

        let shared = Interner.shared { [first.interned, second.interned] }

        #expect(shared == [first, second])
        #expect(storage(shared[0]) == storage(shared[1]))
    }

    @Test func `Outside a table a string stays as it is`() {
        let first = fresh()
        let second = fresh()

        #expect(storage(first.interned) == storage(first))
        #expect(storage(second.interned) != storage(first))
    }

    @Test func `Pull requests loaded from a file share their repo and author`() throws {
        let repo = fresh()
        let avatar = URL(string: "https://avatars.example.com/u/12345678?v=4")!
        var first = PullRequest.fixture(repo: repo, number: 1, authorName: fresh("Someone With A Long Name"))
        var second = PullRequest.fixture(repo: fresh(), number: 2, authorName: fresh("Someone With A Long Name"))
        first.authorAvatarURL = avatar
        second.authorAvatarURL = URL(string: avatar.absoluteString)!
        let store = JSONFileStore<[PullRequest]>(url: url, compact: true)
        try store.save([first, second])

        let loaded = try #require(try store.load())

        #expect(loaded == [first, second])
        #expect(storage(loaded[0].repo) == storage(loaded[1].repo))
        #expect(storage(loaded[0].authorName) == storage(loaded[1].authorName))
    }

    @Test func `Types with their own decoder load what was saved`() throws {
        let avatar = URL(string: "https://avatars.example.com/u/1?v=4")!
        let person = Person(name: "Someone", login: "someone", email: nil, avatarURL: avatar)
        let push = BranchPush.fixture(oldSha: "def456", commits: 3, authorAvatarURL: avatar)
        let bare = BranchPush.fixture(authorName: nil)
        let tag = Tag.fixture(createdAt: .testStart)
        let reference = VulnerabilityReference(type: "FIX", url: URL(string: "https://example.com/fix")!)

        #expect(try roundTrip(person) == person)
        #expect(try roundTrip(push) == push)
        #expect(try roundTrip(bare) == bare)
        #expect(try roundTrip(tag) == tag)
        #expect(try roundTrip(reference) == reference)
    }

    private func roundTrip<Value: Codable & Sendable>(_ value: Value) throws -> Value? {
        let store = JSONFileStore<Value>(url: url)
        try store.save(value)
        return try store.load()
    }
}
