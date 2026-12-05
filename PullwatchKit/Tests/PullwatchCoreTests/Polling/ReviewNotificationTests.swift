import Foundation
import Testing
@testable import PullwatchCore
import PullwatchTestSupport

@Suite struct ReviewNotificationTests {
    let pr = PullRequest.fixture(number: 7, authorId: "me", revision: "r1")

    func event(_ kind: ReviewEvent.Kind) -> ReviewEvent {
        ReviewEvent(kind: kind, pullRequest: pr, people: ["Sam"], count: kind == .comments ? 2 : 0)
    }

    @Test func `Each review kind has its own identifier`() {
        let cases: [(ReviewEvent.Kind, NotificationKind, String)] = [
            (.comments, .reviewComment, ":comments"),
            (.approved, .approved, ":approved"),
            (.changesRequested, .changesRequested, ":changes"),
            (.ready, .readyToComplete, ":ready"),
        ]
        for (reviewKind, kind, suffix) in cases {
            let item = RepositoryItem.review(event(reviewKind))
            #expect(item.kind == kind)
            #expect(item.notificationIdentifier == pr.dedupKey + suffix)
            #expect(item.historyKey == pr.dedupKey)
            #expect(item.watchKind == .pullRequests)
            #expect(item.repository == RepositoryKey(accountId: pr.accountId, repo: pr.repo))
        }
    }

    @Test func `Only planned when its switch is on`() {
        let events = [event(.comments), event(.approved)]
        var allOff = NotificationSettings()
        allOff.reviewComments = false
        allOff.approvals = false
        var onlyApproved = allOff
        onlyApproved.approvals = true
        let off = NotificationPlanner.plan(pullRequests: [], tags: [], reviewEvents: events, settings: allOff)
        let on = NotificationPlanner.plan(pullRequests: [], tags: [], reviewEvents: events, settings: onlyApproved)

        #expect(off.isEmpty)
        #expect(on == [.single(.review(event(.approved)))])
    }

    @Test func `Also when the repository follows new pull requests quietly`() {
        var account = Account.fixture(id: fixedAccountId)
        account.setWatch(WatchSet(prs: true, tags: false, notifyPRs: false), for: pr.repo)
        let settings = NotificationSettings()

        let plans = NotificationPlanner.plan(
            pullRequests: [], tags: [], reviewEvents: [event(.comments)], settings: settings, accounts: [account])

        #expect(plans == [.single(.review(event(.comments)))])
    }

    @Test func `Ready comes before comments`() {
        let settings = NotificationSettings()
        let events = [event(.comments), event(.approved), event(.changesRequested), event(.ready)]

        let plans = NotificationPlanner.plan(pullRequests: [], tags: [], reviewEvents: events, settings: settings)

        #expect(plans == [
            .single(.review(event(.ready))), .single(.review(event(.changesRequested))),
            .single(.review(event(.approved))), .single(.review(event(.comments))),
        ])
    }
}
