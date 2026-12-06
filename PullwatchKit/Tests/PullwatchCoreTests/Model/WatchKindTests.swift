import Foundation
import Testing
@testable import PullwatchCore

@Suite struct WatchKindTests {
    @Test func followingAKindTurnsItsNotificationOn() {
        var watch = WatchSet(prs: false, tags: false, notifyPRs: false, notifyTags: false, notifyCompleted: false)
        watch[follows: .tags] = true
        #expect(watch.tags && watch.notifyTags)
        #expect(!watch.prs)
    }

    @Test func mergedNeedsPullRequests() {
        var watch = WatchSet.none
        watch[follows: .merged] = true
        #expect(watch.completed && watch.prs && watch.notifyPRs && watch.notifyCompleted)

        watch[follows: .pullRequests] = false
        #expect(!watch.prs && !watch.completed)
    }

    @Test func `Azure DevOps and GitHub support reviews`() {
        #expect(ProviderKind.allCases.filter(\.supportsReviews) == [.azureDevOps, .gitHub])
    }

    @Test func `Reviews are off by default, also in old JSON`() throws {
        #expect(!WatchSet.both.reviews)
        let old = try JSONDecoder().decode(WatchSet.self, from: Data(#"{"prs":true,"tags":false}"#.utf8))
        #expect(!old.reviews)
    }

    @Test func `Turning reviews on follows pull requests`() {
        var watch = WatchSet.none
        watch[follows: .reviews] = true
        #expect(watch.reviews && watch.prs && watch.branches && watch.notifyPRs)
        #expect(watch[follows: .reviews])
        #expect(!watch[notifies: .reviews])
        watch[notifies: .reviews] = true
        #expect(!watch[notifies: .reviews])
    }

    @Test func `Turning pull requests off turns reviews off`() {
        var watch = WatchSet.none
        watch[follows: .reviews] = true
        watch[follows: .pullRequests] = false
        #expect(!watch.reviews && !watch.prs)
    }

    @Test func notificationsAreSeparateFromFollowing() {
        var watch = WatchSet.both
        watch[notifies: .pullRequests] = false
        watch[notifies: .merged] = false
        #expect(watch.prs && !watch.notifyPRs && !watch.notifyCompleted)
        for kind in WatchKind.allCases { #expect(watch[follows: kind] == (kind != .merged && kind != .reviews)) }
    }

    @Test(arguments: ["none", "prs", "prsAndTags"])
    func newRepoDefaultsStillDecode(raw: String) throws {
        let decoded = try JSONDecoder().decode(NewRepoDefault.self, from: Data("\"\(raw)\"".utf8))
        #expect(decoded.rawValue == raw)
    }
}
