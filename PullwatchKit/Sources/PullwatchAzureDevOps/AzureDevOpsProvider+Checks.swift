import Foundation
public import PullwatchCore

/// De checks van een PR in Azure DevOps: de statussen die pipelines en andere diensten op de PR
/// zetten (`pullRequests/{id}/statuses`, per context alleen de nieuwste) en de build-policy's
/// (build validation) uit de policy-evaluaties van de PR. Twee verzoeken per PR.
extension AzureDevOpsProvider {
    /// Het type van de policy "Build" (build validation); andere policy's (reviewers, gekoppelde
    /// werkitems) zijn geen checks.
    static let buildPolicyType = "0609b952-1397-4640-95ec-e00a01b2c241"

    /// Mag het token de statussen niet lezen (401 of 403), dan `.needsPermission`; mag het alleen
    /// de policy's niet lezen, dan tellen alleen de statussen. Een PR die niet (meer) bestaat
    /// ontbreekt.
    public func checks(of pullRequests: [PullRequest]) async throws -> [String: PRChecks] {
        var cache: EvaluationCache = [:]
        return try await checks(of: pullRequests, cache: &cache)
    }

    func checks(of pullRequests: [PullRequest], cache: inout EvaluationCache) async throws -> [String: PRChecks] {
        var result: [String: PRChecks] = [:]
        for pr in pullRequests {
            let parts = pr.repo.split(separator: "/", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { continue }
            let statuses: ValueList<StatusDTO>
            do {
                statuses = try await get(
                    baseURL.appending(path: parts[0]).appending(path: "_apis/git/repositories").appending(path: parts[1])
                        .appending(path: "pullRequests").appending(path: String(pr.number)).appending(path: "statuses")
                )
            } catch ProviderError.unauthorized {
                result[pr.dedupKey] = .needsPermission
                continue
            } catch ProviderError.server(status: 404) {
                continue
            }
            var counts = CheckCounts(Self.latest(statuses.value).compactMap { Self.outcome(of: $0.state) })
            // Zonder recht op de policy's: alleen de statussen.
            for evaluation in try await policyEvaluations(of: pr, cache: &cache) ?? []
            where evaluation.configuration.type.id == Self.buildPolicyType && evaluation.configuration.isEnabled != false {
                if let outcome = Self.outcome(ofPolicy: evaluation.status) { counts.add(outcome) }
            }
            result[pr.dedupKey] = .counts(counts)
        }
        return result
    }

    /// De policy-evaluaties van een PR, één keer per PR in `cache` (ook als ze niet te lezen
    /// waren). nil: niet te lezen (401, 403, 404) of het project van de PR is onbekend.
    func policyEvaluations(of pr: PullRequest, cache: inout EvaluationCache) async throws -> [EvaluationList.Evaluation]? {
        if let cached = cache[pr.dedupKey] { return cached }
        let parts = pr.repo.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2, let projectId = projectIds[pr.dedupKey] else { return nil }
        let evaluations: [EvaluationList.Evaluation]?
        do {
            let list: EvaluationList = try await get(
                baseURL.appending(path: parts[0]).appending(path: "_apis/policy/evaluations"),
                apiVersion: "7.1-preview.1",
                query: [URLQueryItem(name: "artifactId", value: "vstfs:///CodeReview/CodeReviewId/\(projectId)/\(pr.number)")]
            )
            evaluations = list.value
        } catch ProviderError.unauthorized, ProviderError.server(status: 404) {
            evaluations = nil
        }
        cache[pr.dedupKey] = .some(evaluations)
        return evaluations
    }

    /// Co-auteurs, checks en reviews in één keer; de policy-evaluaties van een PR gaan voor checks
    /// en reviews samen in één verzoek. Een fout telt alleen als niets lukte.
    public func details(of pullRequests: [PullRequest], coAuthorsOf: Set<String>, checksOf: Set<String>, reviewsOf: Set<String>) async throws -> PRDetails {
        let forCoAuthors = pullRequests.filter { coAuthorsOf.contains($0.dedupKey) }
        let forChecks = pullRequests.filter { checksOf.contains($0.dedupKey) }
        let forReviews = pullRequests.filter { reviewsOf.contains($0.dedupKey) }
        var details = PRDetails()
        var failure: (any Error)?
        var cache: EvaluationCache = [:]
        if !forCoAuthors.isEmpty {
            do { details.coAuthors = try await coAuthors(of: forCoAuthors) } catch { failure = error }
        }
        if !forChecks.isEmpty {
            do { details.checks = try await checks(of: forChecks, cache: &cache) } catch { failure = failure ?? error }
        }
        if !forReviews.isEmpty {
            do { details.reviews = try await reviews(of: forReviews, cache: &cache) } catch { failure = failure ?? error }
        }
        if let failure, details.coAuthors.isEmpty, details.checks.isEmpty, details.reviews.isEmpty { throw failure }
        return details
    }

    /// Per context (genre en naam) de nieuwste status: een pipeline zet er bij elke iteratie een
    /// nieuwe bij.
    static func latest(_ statuses: [StatusDTO]) -> [StatusDTO] {
        var byContext: [String: StatusDTO] = [:]
        for status in statuses {
            let key = "\(status.context?.genre ?? "")/\(status.context?.name ?? "\(status.id ?? 0)")"
            if let known = byContext[key],
               (known.iterationId ?? 0, known.id ?? 0) >= (status.iterationId ?? 0, status.id ?? 0) { continue }
            byContext[key] = status
        }
        return Array(byContext.values)
    }

    /// `GitStatusState`; `notSet` telt niet mee.
    static func outcome(of state: String?) -> CheckOutcome? {
        switch state {
        case "succeeded": .passed
        case "notApplicable": .skipped
        case "failed", "error": .failed
        case "pending": .pending
        default: nil
        }
    }

    /// `PolicyEvaluationStatus` van een build-policy.
    static func outcome(ofPolicy status: String?) -> CheckOutcome? {
        switch status {
        case "approved": .passed
        case "notApplicable": .skipped
        case "rejected", "broken": .failed
        case "queued", "running": .pending
        default: nil
        }
    }

    struct StatusDTO: Decodable {
        struct Context: Decodable {
            let name: String?
            let genre: String?
        }
        let id: Int?
        let state: String?
        let iterationId: Int?
        let context: Context?
    }

    typealias EvaluationCache = [String: [EvaluationList.Evaluation]?]

    struct EvaluationList: Decodable {
        struct Evaluation: Decodable {
            struct Configuration: Decodable {
                struct PolicyType: Decodable { let id: String }
                let isEnabled: Bool?
                let isBlocking: Bool?
                let type: PolicyType
            }
            let status: String?
            let configuration: Configuration
        }
        let value: [Evaluation]
    }
}
