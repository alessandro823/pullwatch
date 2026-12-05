import Foundation
import Testing
@testable import PullwatchCore
import PullwatchTestSupport

@Suite struct PRReviewsTests {
    let alice = ReviewPerson(id: "alice", name: "Alice")

    @Test func `Old pull request JSON has no reviews`() throws {
        let pr = PullRequest.fixture(number: 7)
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(pr)) as? [String: Any])
        object.removeValue(forKey: "reviews")
        let decoded = try JSONDecoder().decode(PullRequest.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(decoded.reviews == nil)
    }

    @Test func `Round trip keeps the state`() throws {
        let comment = ReviewComment(id: "c1", author: alice, createdAt: Date(timeIntervalSince1970: 1_000))
        let state = ReviewState(approvedBy: [alice], changesRequestedBy: [], comments: [comment], isReady: true)
        var pr = PullRequest.fixture(number: 7)
        pr.reviews = .state(state)
        let decoded = try JSONDecoder().decode(PullRequest.self, from: JSONEncoder().encode(pr))
        #expect(decoded.reviews == .state(state))

        pr.reviews = .needsPermission
        let again = try JSONDecoder().decode(PullRequest.self, from: JSONEncoder().encode(pr))
        #expect(again.reviews == .needsPermission)
    }

    @Test func `Default details asks reviews only for reviewsOf`() async throws {
        let one = PullRequest.fixture(number: 7), two = PullRequest.fixture(number: 8)
        let provider = MockProvider()
        await provider.set(reviews: [one.dedupKey: .state(ReviewState(approvedBy: [alice]))])

        let details = try await provider.details(of: [one, two], coAuthorsOf: [], checksOf: [], reviewsOf: [one.dedupKey])

        #expect(await provider.reviewRequests == [[one.dedupKey]])
        #expect(details.reviews[one.dedupKey] == .state(ReviewState(approvedBy: [alice])))
        #expect(details.reviews[two.dedupKey] == nil)
    }
}
