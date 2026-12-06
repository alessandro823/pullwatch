import Foundation
import PullwatchCore

/// De reviews van je eigen PR's, in dezelfde GraphQL-vraag als co-auteurs en checks
/// (`GitHubProvider+Details`): wie nu goedkeurt of wijzigingen vraagt (de laatste mening per
/// persoon), de nieuwste reacties (gewone comments, review-samenvattingen met tekst en comments
/// in de code) en of GitHub de PR klaar vindt om te mergen. Zonder de tekst van een reactie: de
/// melding noemt alleen wie en hoeveel.
enum ReviewFields {
    /// Hoeveel reacties een PR hooguit meegeeft, de nieuwste (`ReviewState.comments`).
    static let commentLimit = 50

    /// De velden per PR; `mergeState` uit op een server die `mergeStateStatus` niet kent.
    static func selection(mergeState: Bool) -> String {
        let author = "author { __typename login }"
        return [
            mergeState ? "mergeStateStatus isDraft" : "isDraft",
            "latestOpinionatedReviews(first: 20) { nodes { \(author) state } }",
            "reviews(last: 20) { nodes { databaseId \(author) body createdAt } }",
            "comments(last: 50) { nodes { databaseId \(author) createdAt } }",
            // Twintig draden: elke draad is een eigen verbinding en telt mee in de GraphQL-limiet.
            "reviewThreads(last: 20) { nodes { comments(last: 20) { nodes { databaseId \(author) createdAt publishedAt } } } }",
        ].joined(separator: "\n      ")
    }

    /// De velden waarvan een weigering (`FORBIDDEN`) de reviews van die PR raakt. Niet
    /// `mergeStateStatus`: zonder dat veld komen de reviews nog, alleen niet of hij klaar is.
    static let paths: Set<String> = ["latestOpinionatedReviews", "reviews", "comments", "reviewThreads"]

    /// Velden die alleen de reviews vragen: kent de server er een niet, dan gaan de reviews uit
    /// en blijven de checks.
    static let ownFields = ["latestOpinionatedReviews", "reviewThreads", "reviews", "publishedAt"]

    /// Een fout van een server die een van `ownFields` niet kent.
    static func isUnknown(_ errors: [GraphQLError]?) -> Bool {
        GraphQLSchemaMismatch.matches(errors)
            && (errors ?? []).contains { error in ownFields.contains { error.message?.contains("'\($0)'") == true } }
    }

    /// `Actor`: een gebruiker (`User`), een app (`Bot`) of iets anders; nil bij een verwijderd account.
    struct Author: Decodable {
        let __typename: String?
        let login: String

        var person: ReviewPerson { ReviewPerson(id: login, name: login, isBot: __typename == "Bot") }
    }

    struct Opinions: Decodable { let nodes: [Opinion?]? }
    /// De laatste review van één persoon die iets vond: `APPROVED`, `CHANGES_REQUESTED`, of
    /// `COMMENTED` en `DISMISSED`, die niet meetellen.
    struct Opinion: Decodable {
        let author: Author?
        let state: String?
    }

    struct Reviews: Decodable { let nodes: [Review?]? }
    struct Review: Decodable {
        let databaseId: Int?
        let author: Author?
        let body: String?
        let createdAt: String?
    }

    struct Comments: Decodable { let nodes: [Comment?]? }
    struct Comment: Decodable {
        let databaseId: Int?
        let author: Author?
        let createdAt: String?
        /// Bij een comment in de code: wanneer de review verstuurd werd. `createdAt` is dan het
        /// moment van het concept, soms dagen eerder.
        let publishedAt: String?
    }

    struct Threads: Decodable { let nodes: [Thread?]? }
    struct Thread: Decodable { let comments: Comments? }

    /// `MergeStateStatus`: `CLEAN` en `HAS_HOOKS` zijn klaar; `UNKNOWN` (GitHub rekent nog) of
    /// geen veld is onbekend; de rest (`BLOCKED`, `BEHIND`, `DIRTY`, `UNSTABLE`, `DRAFT`) niet.
    static func isReady(_ status: String?, isDraft: Bool?) -> Bool? {
        if isDraft == true { return false }
        switch status {
        case "CLEAN", "HAS_HOOKS": return true
        case nil, "UNKNOWN": return nil
        default: return false
        }
    }
}

extension PRDetailQuery.Response.PullRequestNode {
    /// De stand van de reviews uit de gevraagde velden.
    var reviewState: ReviewState {
        var state = ReviewState(isReady: ReviewFields.isReady(mergeStateStatus, isDraft: isDraft))
        for opinion in (latestOpinionatedReviews?.nodes ?? []).compactMap({ $0 }) {
            guard let person = opinion.author?.person else { continue }
            switch opinion.state {
            case "APPROVED": state.approvedBy.append(person)
            case "CHANGES_REQUESTED": state.changesRequestedBy.append(person)
            default: break
            }
        }
        var comments: [ReviewComment] = []
        func add(_ id: String, _ author: ReviewFields.Author?, _ createdAt: String?) {
            guard let author, let date = createdAt.flatMap(DateParsing.parse) else { return }
            comments.append(ReviewComment(id: id, author: author.person, createdAt: date))
        }
        for comment in (self.comments?.nodes ?? []).compactMap({ $0 }) {
            guard let id = comment.databaseId else { continue }
            add("issue-\(id)", comment.author, comment.createdAt)
        }
        // Een review-samenvatting met tekst is een reactie; zonder tekst alleen een mening.
        for review in (reviews?.nodes ?? []).compactMap({ $0 }) {
            guard let id = review.databaseId, review.body?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else { continue }
            add("review-\(id)", review.author, review.createdAt)
        }
        for thread in (reviewThreads?.nodes ?? []).compactMap({ $0 }) {
            for comment in (thread.comments?.nodes ?? []).compactMap({ $0 }) {
                guard let id = comment.databaseId else { continue }
                add("thread-\(id)", comment.author, comment.publishedAt ?? comment.createdAt)
            }
        }
        state.comments = Array(comments.sorted { $0.createdAt < $1.createdAt }.suffix(ReviewFields.commentLimit))
        return state
    }
}

extension PRDetailQuery.Response {
    /// GitHub weigerde `mergeStateStatus` (`FORBIDDEN`); het veld is verplicht, dus de hele PR
    /// kwam dan leeg terug.
    var refusesMergeState: Bool {
        (errors ?? []).contains { error in error.isForbidden && error.path?.contains(.key("mergeStateStatus")) == true }
    }

    /// De aliassen (`pr0`, …) waarvan GitHub een veld van de reviews weigerde.
    var forbiddenReviewAliases: Set<String> {
        var result: Set<String> = []
        for error in errors ?? [] where error.isForbidden {
            let path = error.path ?? []
            guard path.contains(where: { if case .key(let key) = $0 { ReviewFields.paths.contains(key) } else { false } }),
                case .key(let alias)? = path.first
            else { continue }
            result.insert(alias)
        }
        return result
    }
}
