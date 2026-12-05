import AppKit
import Observation
import PullwatchCore

nonisolated private let logger = Log(category: "app")

/// De branches van de gevolgde repo's: de boom zoals hij nu is (`trees`, uit seen.json van de
/// poll-engine) en de pushes die Pullwatch zag (branches.json). Ze tellen niet mee als ongelezen
/// en geven geen melding.
@Observable
final class BranchesModel {
    private(set) var log: BranchLog
    /// Per gevolgde repo de branches met hun ouder en afstand; gezet na elke branch-poll.
    var trees: [RepoBranches] = []

    @ObservationIgnored private let store: JSONFileStore<BranchLog>?

    /// `nil` houdt alles in het geheugen (tests).
    init(store: JSONFileStore<BranchLog>?) {
        self.store = store
        var initial = BranchLog()
        do {
            initial = try store?.load() ?? BranchLog()
        } catch {
            logger.error("branches onleesbaar, start leeg: \(error.localizedDescription)")
        }
        log = initial
    }

    /// Voegt de pushes van een branch-poll toe, snoeit op de bewaartermijn en bewaart het resultaat.
    func apply(_ pushes: [BranchPush], retention: HistoryRetention, now: Date) {
        mutate { log in
            let added = log.add(pushes)
            let pruned = log.prune(now: now, retention: retention)
            return added || pruned
        }
    }

    /// Na een kortere bewaartermijn in Instellingen.
    func prune(retention: HistoryRetention, now: Date = Date()) {
        mutate { $0.prune(now: now, retention: retention) }
    }

    func removeAccount(_ id: UUID) {
        mutate { log in
            let before = log.pushes.count
            log.removeAccount(id)
            return log.pushes.count != before
        }
        trees.removeAll { $0.accountId == id }
    }

    /// De pushes naar één branch, nieuwste eerst.
    func pushes(accountId: UUID, repo: String, branch: String) -> [BranchPush] {
        log.pushes.filter {
            $0.accountId == accountId && $0.branch == branch && $0.repo.caseInsensitiveCompare(repo) == .orderedSame
        }
    }

    func open(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    /// Past de log aan op één kopie en bewaart hem alleen als `change` zegt dat er iets
    /// veranderde; zonder de hele log te vergelijken, want dat kost elke tick tijd.
    private func mutate(_ change: (inout BranchLog) -> Bool) {
        var updated = log
        guard change(&updated) else { return }
        log = updated
        save()
    }

    private func save() {
        guard let store else { return }
        do {
            try store.save(log)
        } catch {
            logger.error("branches opslaan mislukt: \(error.localizedDescription)")
        }
    }
}
