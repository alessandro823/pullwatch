import Foundation
public import PullwatchCore

/// De reviews van een PR in Azure DevOps: de stemmen van de reviewers (uit de PR-lijst), de
/// reacties uit de threads van de PR en of de PR klaar is (policy-evaluaties en `mergeStatus`).
extension AzureDevOpsProvider {
    static let newestCommentLimit = 50

    public func reviews(of pullRequests: [PullRequest]) async throws -> [String: PRReviews] {
        var cache: EvaluationCache = [:]
        return try await reviews(of: pullRequests, cache: &cache)
    }

    /// Mag het token de threads niet lezen (401 of 403), dan `.needsPermission`; een PR die niet
    /// (meer) bestaat ontbreekt.
    func reviews(of pullRequests: [PullRequest], cache: inout EvaluationCache) async throws -> [String: PRReviews] {
        var result: [String: PRReviews] = [:]
        for pr in pullRequests {
            let parts = pr.repo.split(separator: "/", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { continue }
            let threads: ValueList<ThreadDTO>
            do {
                threads = try await get(
                    baseURL.appending(path: parts[0]).appending(path: "_apis/git/repositories").appending(path: parts[1])
                        .appending(path: "pullRequests").appending(path: String(pr.number)).appending(path: "threads")
                )
            } catch ProviderError.unauthorized {
                result[pr.dedupKey] = .needsPermission
                continue
            } catch ProviderError.server(status: 404) {
                continue
            }
            let people = (reviewers[pr.dedupKey] ?? []).filter { $0.isContainer != true }
            func persons(where votes: [Int]) -> [ReviewPerson] {
                people.filter { votes.contains($0.vote ?? 0) }.map {
                    ReviewPerson(id: $0.id, name: $0.displayName, isBot: Self.isBot(uniqueName: $0.uniqueName, displayName: $0.displayName))
                }
            }
            let evaluations = try await policyEvaluations(of: pr, cache: &cache)
            result[pr.dedupKey] = .state(ReviewState(
                approvedBy: persons(where: [10, 5]),
                changesRequestedBy: persons(where: [-10, -5]),
                comments: Self.newestComments(threads.value),
                isReady: Self.isReady(pr, mergeStatus: mergeStatuses[pr.dedupKey], evaluations: evaluations)
            ))
        }
        return result
    }

    /// Klaar: geen draft, de merge slaagt en elke blokkerende policy is goedgekeurd of niet van
    /// toepassing. nil: Azure DevOps zegt het (nog) niet, of de policy's zijn niet te lezen.
    static func isReady(_ pr: PullRequest, mergeStatus: String?, evaluations: [EvaluationList.Evaluation]?) -> Bool? {
        if pr.isDraft { return false }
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
