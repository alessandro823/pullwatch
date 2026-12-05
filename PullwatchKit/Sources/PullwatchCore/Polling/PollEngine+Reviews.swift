import Foundation
import os

private let logger = Log(category: "engine")

/// Reacties, goedkeuringen, gevraagde wijzigingen en "klaar om te mergen" op eigen open PR's:
/// welke PR's hun reviews vragen (`reviewCandidates`) en wat er nieuw is tegenover de vorige poll
/// (`handleReviews`).
extension PollEngine {
    /// De eigen open PR's, zonder drafts, in repo's waarvan de reviews gevolgd worden, nieuwste
    /// eerst, hooguit `reviewLimit`. Bij elke poll, los van de checks.
    static func reviewCandidates(open: [PullRequest], settings: FilterSettings, userId: String) -> [PullRequest] {
        var seen: Set<String> = []
        return Array(open
            .filter { pr in
                pr.state == .open && !pr.isDraft && isOwn(pr, userId: userId)
                    && settings.watch(for: pr.repo).reviews && seen.insert(pr.dedupKey).inserted
            }
            .sorted { $0.createdAt > $1.createdAt }
            .prefix(reviewLimit))
    }

    /// Vergelijkt de opgehaalde reviews met de bewaarde `ReviewMark` en geeft wat nieuw is. Geen
    /// mark seedt stil. Een goedkeuring in dezelfde poll als "klaar" geeft alleen "klaar"; wie in deze poll
    /// ook een goedkeuring of gevraagde wijzigingen gaf, telt niet mee als reactie (de samenvatting
    /// van een review). `.needsPermission` laat de mark staan.
    func handleReviews(_ fetched: Fetched, account: Account, at t: Date) -> [ReviewEvent] {
        // Marks bestaan alleen voor PR's uit de selectie van de laatste geslaagde poll: de rest
        // (repo uit, draft, gesloten, buiten de limiet, schakelaar uit) vergeet, zodat een latere
        // terugkeer stil seedt in plaats van een oud verschil te melden.
        if let selection = fetched.reviewSelection {
            let prefix = "\(account.id.uuidString):"
            state.reviews = state.reviews.filter { !$0.key.hasPrefix(prefix) || selection.contains($0.key) }
        }
        var events: [ReviewEvent] = []
        let open = Dictionary(fetched.pullRequests.map { ($0.dedupKey, $0) }, uniquingKeysWith: { first, _ in first })
        let userId = fetched.userId.lowercased()
        let isMe = { (id: String) in id.lowercased() == userId }
        for (key, found) in fetched.reviews {
            guard var pr = open[key] else { continue }
            guard case .state(let new) = found else {
                logger.notice("reviews ophalen geweigerd: rechten ontbreken")
                continue
            }
            pr.reviews = found
            let mark = state.reviews[key]
            defer {
                state.reviews[key] = ReviewMark(
                    commentIds: Set(new.comments.map(\.id)),
                    approvedBy: Set(new.approvedBy.map(\.id)),
                    changesRequestedBy: Set(new.changesRequestedBy.map(\.id)),
                    isReady: new.isReady ?? mark?.isReady,
                    at: t
                )
            }
            guard let mark else { continue }

            let newApprovers = new.approvedBy.filter { !mark.approvedBy.contains($0.id) }
            let newRequesters = new.changesRequestedBy.filter { !mark.changesRequestedBy.contains($0.id) }
            let reviewers = Set((newApprovers + newRequesters).map(\.id))
            let comments = new.comments.filter {
                !mark.commentIds.contains($0.id) && !isMe($0.author.id) && !$0.author.isBot
                    && !reviewers.contains($0.author.id)
            }
            if !comments.isEmpty {
                events.append(ReviewEvent(
                    kind: .comments, pullRequest: pr, people: Self.uniqueNames(comments.map(\.author)),
                    count: comments.count
                ))
            }
            let isNowReady = new.isReady == true && mark.isReady != true
            let approvers = newApprovers.filter { !isMe($0.id) }
            if !approvers.isEmpty && !isNowReady {
                events.append(ReviewEvent(kind: .approved, pullRequest: pr, people: Self.uniqueNames(approvers)))
            }
            let requesters = newRequesters.filter { !isMe($0.id) }
            if !requesters.isEmpty {
                events.append(ReviewEvent(kind: .changesRequested, pullRequest: pr, people: Self.uniqueNames(requesters)))
            }
            if isNowReady {
                events.append(ReviewEvent(kind: .ready, pullRequest: pr, people: []))
            }
        }
        return events
    }

    private static func uniqueNames(_ people: [ReviewPerson]) -> [String] {
        var seen: Set<String> = []
        return people.map(\.name).filter { seen.insert($0).inserted }
    }
}

extension ReviewEvent.Kind {
    /// Volgorde bij gelijke PR in `PollResult.reviewEvents`.
    var sortRank: Int {
        switch self {
        case .comments: 0
        case .approved: 1
        case .changesRequested: 2
        case .ready: 3
        }
    }
}
