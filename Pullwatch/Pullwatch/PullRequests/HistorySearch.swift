import Foundation
import PullwatchCore

/// Wat de tabel van PR's of Tags toont bij een zoektekst en filters, los van de view: met
/// duizenden items kost zoeken tientallen milliseconden, en dat hoort niet bij elke toetsaanslag
/// op de main thread.
nonisolated struct HistorySearch: Sendable {
    let text: String
    let kind: ItemKind
    let group: HistoryGroup.ID?
    let authors: Set<String>
    let repos: [HistoryRepo]
    let tagFilter: TagFilter
    let sortOrder: [KeyPathComparator<HistoryItem>]
    let providerKinds: [UUID: ProviderKind]

    struct Result: Equatable, Sendable {
        var rows: [HistoryItem] = []
        /// Auteurs die bij de zoektekst passen en nog geen token zijn, als voorstel.
        var suggestedAuthors: [String] = []
    }

    /// Of er tekst gezocht wordt; zonder tekst is het snel genoeg voor de main thread.
    var hasText: Bool {
        !text.trimmingCharacters(in: .whitespaces).isEmpty
    }

    func run(in history: History) -> Result {
        let found = history.search(text, kind: kind, group: group, providerKinds: providerKinds).filter { item in
            (authors.isEmpty || item.entry.author.map(authors.contains) == true)
                && (repos.isEmpty || repos.contains {
                    $0.accountId == item.entry.accountId && $0.repo.caseInsensitiveCompare(item.entry.repo) == .orderedSame
                })
                && tagFilter.includes(item.entry)
        }
        var result = Result(rows: found.sorted(using: sortOrder))
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty {
            let names = Set(history.items.compactMap(\.entry.author)
                .filter { $0.localizedCaseInsensitiveContains(trimmed) && !authors.contains($0) })
            result.suggestedAuthors = Array(names.sorted().prefix(5))
        }
        return result
    }

    @concurrent func runInBackground(in history: History) async -> Result {
        run(in: history)
    }
}
