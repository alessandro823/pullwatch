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

    /// 200 PR's van dezelfde auteur in dezelfde repo, elk met een eigen link.
    let pullRequests = (1...200).map { number in
        PullRequest.fixture(
            repo: "acme-corporation/payments-service", number: number, authorName: "Someone With A Long Name"
        )
    }

    @Test func `Repeated URLs and names are decoded once`() throws {
        let data = try JSONEncoder().encode(pullRequests)
        let table = Interner()

        let decoded = try Interner.$current.withValue(table) {
            try JSONDecoder().decode([PullRequest].self, from: data)
        }

        #expect(decoded == pullRequests)
        // Eén link per PR; de repo en de auteursnaam maar één keer.
        #expect(table.counts.urls == 200)
        #expect(table.counts.strings < 210)
    }

    /// `BranchPush` heeft de gegenereerde decoder: ook die gaat langs de overloads.
    @Test func `A synthesized decoder shares its strings and URLs too`() throws {
        let avatar = URL(string: "https://avatars.example.com/u/12345678?v=4")!
        let pushes = (1...50).map { number in
            BranchPush.fixture(
                repo: "acme-corporation/payments-service", branch: "feature/long-branch-name", newSha: "sha\(number)",
                authorName: "Someone With A Long Name", authorAvatarURL: avatar
            )
        }
        let data = try JSONEncoder().encode(pushes)
        let table = Interner()

        let decoded = try Interner.$current.withValue(table) {
            try JSONDecoder().decode([BranchPush].self, from: data)
        }

        #expect(decoded == pushes)
        // De repo, de branch, de auteur, en per push de link; de foto één keer.
        #expect(table.counts.strings == 3)
        #expect(table.counts.urls == 2)
    }

    @Test func `Without a table nothing is collected`() throws {
        let data = try JSONEncoder().encode(pullRequests)

        let decoded = try JSONDecoder().decode([PullRequest].self, from: data)

        #expect(decoded == pullRequests)
        #expect(Interner.current == nil)
    }

    @Test func `Short strings are not collected`() {
        let table = Interner()

        _ = table.string("main")
        _ = table.string("a-much-longer-branch-name")

        #expect(table.counts.strings == 1)
    }
}
