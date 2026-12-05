import Foundation
import PullwatchCore
import Testing

@testable import Pullwatch

/// Hoe vaak `HistoryModel` het overzicht laat bijwerken: elke keer kost dat een rondgang langs
/// de hele geschiedenis op de main thread.
@MainActor @Suite struct HistoryModelTests {
    let directory = FileManager.default.temporaryDirectory.appending(path: "history-\(UUID().uuidString)")
    let suite = "HistoryModelTests-\(UUID().uuidString)"

    private func model() throws -> (HistoryModel, Changes) {
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.set(directory.path(percentEncoded: false), forKey: "PullwatchDataDirectory")
        let services = AppServices(defaults: defaults)
        let model = HistoryModel(services: services, accounts: AccountsModel(services: services))
        let changes = Changes()
        model.didChangeHistory = { changes.seen.append($0) }
        return (model, changes)
    }

    private func pullRequest(_ number: Int) -> PullRequest {
        PullRequest(
            accountId: UUID(), repo: "o/r", number: number, title: "t", authorId: "a", authorName: "a",
            isDraft: false, createdAt: .now, webURL: URL(string: "https://example.com/\(number)")!
        )
    }

    @Test func `A poll without news changes nothing`() throws {
        let (model, changes) = try model()

        model.apply(.empty, retention: .forever, now: .now)

        #expect(changes.seen.isEmpty)
    }

    @Test func `A poll with news reports one change of the items`() throws {
        let (model, changes) = try model()
        var result = PollResult.empty
        result.newPullRequests = [pullRequest(1)]
        result.syncedPullRequests = [pullRequest(2)]

        model.apply(result, retention: .forever, now: .now)

        #expect(changes.seen == [.items])
        #expect(model.history.items.count == 2)
    }

    @Test func `Marking as read reports a change of the read state`() throws {
        let (model, changes) = try model()
        var result = PollResult.empty
        result.newPullRequests = [pullRequest(1)]
        model.apply(result, retention: .forever, now: .now)
        let id = try #require(model.history.items.first?.id)

        model.markRead(id)

        #expect(changes.seen == [.items, .readState])
        #expect(model.unreadCount == 0)
    }
}

/// Wat `didChangeHistory` meldde, op volgorde.
@MainActor private final class Changes {
    var seen: [HistoryChange] = []
}
