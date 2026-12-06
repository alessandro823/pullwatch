import Foundation
import Testing
@testable import PullwatchCore

@Suite struct ReviewNotificationSettingsTests {
    @Test func `Review switches are on by default, also in old settings`() throws {
        let old = try JSONDecoder().decode(NotificationSettings.self, from: Data(#"{"pullRequests":true}"#.utf8))
        for settings in [NotificationSettings(), old] {
            #expect(settings.reviewComments && settings.approvals && settings.changesRequested && settings.readyToComplete)
            for kind in [NotificationKind.reviewComment, .approved, .changesRequested, .readyToComplete] {
                #expect(settings[kind])
                #expect(NotificationKind.switchable.contains(kind))
            }
        }
        var settings = NotificationSettings()
        settings[.approved] = false
        #expect(!settings.approvals)
    }

    @Test func `Ready is the strongest review notification`() {
        let ready = NotificationImportance.of(.readyToComplete).relevance
        let changes = NotificationImportance.of(.changesRequested).relevance
        let approved = NotificationImportance.of(.approved).relevance
        let comment = NotificationImportance.of(.reviewComment).relevance
        #expect(ready > changes && changes > approved && approved > comment)
    }
}
