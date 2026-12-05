public import Foundation

/// Iemand die een review of reactie op een PR gaf, teruggebracht tot wat de meldingen nodig hebben.
public struct ReviewPerson: Codable, Hashable, Sendable {
    /// Stabiele id bij de dienst (GitHub-login, Azure DevOps-id), om dezelfde persoon te herkennen.
    public var id: String
    public var name: String
    public var isBot: Bool

    public init(id: String, name: String, isBot: Bool = false) {
        self.id = id
        self.name = name
        self.isBot = isBot
    }
}

/// Eén reactie op een PR: wie, wanneer, zonder de tekst.
public struct ReviewComment: Codable, Hashable, Sendable {
    public var id: String
    public var author: ReviewPerson
    public var createdAt: Date

    public init(id: String, author: ReviewPerson, createdAt: Date) {
        self.id = id
        self.author = author
        self.createdAt = createdAt
    }
}

/// De stand van de reviews van een PR.
public struct ReviewState: Codable, Hashable, Sendable {
    /// Wie nu goedkeurt.
    public var approvedBy: [ReviewPerson]
    /// Wie nu wijzigingen vraagt.
    public var changesRequestedBy: [ReviewPerson]
    /// De nieuwste reacties, hooguit 50.
    public var comments: [ReviewComment]
    /// Of de PR klaar is om te mergen volgens de dienst; nil als de dienst dat niet zegt.
    public var isReady: Bool?

    public init(
        approvedBy: [ReviewPerson] = [],
        changesRequestedBy: [ReviewPerson] = [],
        comments: [ReviewComment] = [],
        isReady: Bool? = nil
    ) {
        self.approvedBy = approvedBy
        self.changesRequestedBy = changesRequestedBy
        self.comments = comments
        self.isReady = isReady
    }
}

/// Wat Pullwatch van de reviews van een PR weet.
public enum PRReviews: Codable, Hashable, Sendable {
    /// De stand (ook leeg: nog geen review).
    case state(ReviewState)
    /// De dienst weigert de reviews te geven: het token of de GitHub App mist het recht.
    case needsPermission

    public var reviewState: ReviewState? {
        if case .state(let state) = self { return state }
        return nil
    }
}
