import Foundation
public import PullwatchCore

/// De reviews van een PR in Azure DevOps: de stemmen van de reviewers (uit de PR-lijst), de
/// reacties uit de threads van de PR en of de PR klaar is (policy-evaluaties en `mergeStatus`).
private let logger = Log(category: "Reviews")

extension AzureDevOpsProvider {
    static let newestCommentLimit = 50

    public func reviews(of pullRequests: [PullRequest]) async throws -> [String: PRReviews] {
        var cache: EvaluationCache = [:]
        return try await reviews(of: pullRequests, cache: &cache)
    }

    /// Mag het token de threads niet lezen (401 of 403), dan `.needsPermission`; een PR die niet
    /// (meer) bestaat ontbreekt. Een andere fout bij één PR (500, onleesbaar antwoord) laat alleen
    /// die PR weg, zodat de engine zijn vorige stand houdt en de andere PR's gewoon meedoen; een
    /// limiet of annulering stopt wel de hele aanroep.
    func reviews(of pullRequests: [PullRequest], cache: inout EvaluationCache) async throws -> [String: PRReviews] {
        var result: [String: PRReviews] = [:]
        for pr in pullRequests {
            do {
                if let reviews = try await reviews(of: pr, cache: &cache) { result[pr.dedupKey] = reviews }
            } catch let error as ProviderError {
                if case .rateLimited = error { throw error }
                logger.notice("reviews van \(pr.dedupKey) overgeslagen: \(error.userMessage)")
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                logger.notice("reviews van \(pr.dedupKey) overgeslagen: \(error.localizedDescription)")
            }
        }
        return result
    }

    private func reviews(of pr: PullRequest, cache: inout EvaluationCache) async throws -> PRReviews? {
        let parts = pr.repo.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        let threads: ValueList<ThreadDTO>
        do {
            threads = try await get(
                baseURL.appending(path: parts[0]).appending(path: "_apis/git/repositories").appending(path: parts[1])
                    .appending(path: "pullRequests").appending(path: String(pr.number)).appending(path: "threads")
            )
        } catch ProviderError.unauthorized {
            return .needsPermission
        } catch ProviderError.server(status: 404) {
            return nil
        }
        let reviewers = self.reviewers[pr.dedupKey] ?? []
        let people = reviewers.filter { $0.isContainer != true }
        func persons(where votes: [Int]) -> [ReviewPerson] {
            people.filter { votes.contains($0.vote ?? 0) }.map {
                ReviewPerson(id: $0.id, name: $0.displayName, isBot: Self.isBot(uniqueName: $0.uniqueName, displayName: $0.displayName))
            }
        }
        let evaluations = try await policyEvaluations(of: pr, cache: &cache)
        return .state(ReviewState(
            approvedBy: persons(where: [10, 5]),
            changesRequestedBy: persons(where: [-10, -5]),
            comments: Self.newestComments(threads.value),
            isReady: Self.isReady(pr, mergeStatus: mergeStatuses[pr.dedupKey], evaluations: evaluations, reviewers: reviewers)
        ))
    }

    /// Klaar: geen draft, de merge slaagt, elke blokkerende policy is goedgekeurd of niet van
    /// toepassing en elke reviewer die op de PR als verplicht staat (ook een groep) heeft
    /// goedgekeurd (stem 5 of hoger). nil: Azure DevOps zegt het (nog) niet, of de policy's zijn
    /// niet te lezen.
    static func isReady(
        _ pr: PullRequest, mergeStatus: String?, evaluations: [EvaluationList.Evaluation]?,
        reviewers: [PullRequestDTO.Reviewer] = []
    ) -> Bool? {
        if pr.isDraft { return false }
        if reviewers.contains(where: { $0.isRequired == true && ($0.vote ?? 0) < 5 }) { return false }
        switch mergeStatus {
        case "succeeded": break
        case "conflicts", "rejectedByPolicy", "failure": return false
        default: return nil // queued, notSet of ontbreekt
        }
        guard let evaluations else { return nil }
        return evaluations
            .filter { $0.configuration.isBlocking == true && $0.configuration.isEnabled != false }
            .allSatisfy { $0.status == "approved" || $0.status == "notApplicable" }
    }

    /// De tekstreacties (geen systeemberichten, niet verwijderd), de nieuwste `newestCommentLimit`.
    static func newestComments(_ threads: [ThreadDTO]) -> [ReviewComment] {
        var comments: [ReviewComment] = []
        for thread in threads {
            for comment in thread.comments ?? []
            where comment.commentType == "text" && comment.isDeleted != true {
                guard let author = comment.author, let published = comment.publishedDate.flatMap(DateParsing.parse) else { continue }
                comments.append(ReviewComment(
                    id: "\(thread.id)/\(comment.id)",
                    author: ReviewPerson(id: author.id, name: author.displayName, isBot: isBot(uniqueName: author.uniqueName, displayName: author.displayName)),
                    createdAt: published
                ))
            }
        }
        return Array(comments.sorted { $0.createdAt > $1.createdAt }.prefix(newestCommentLimit))
    }

    /// Een dienstaccount (zoals "Project Collection Build Service") heeft geen e-mailadres.
    static func isBot(uniqueName: String?, displayName: String) -> Bool {
        !(uniqueName ?? "").contains("@") || displayName.hasSuffix("Build Service")
    }

    struct ThreadDTO: Decodable {
        struct Comment: Decodable {
            let id: Int
            let author: PullRequestDTO.Identity?
            let publishedDate: String?
            let commentType: String?
            let isDeleted: Bool?
        }
        let id: Int
        let comments: [Comment]?
    }
}
