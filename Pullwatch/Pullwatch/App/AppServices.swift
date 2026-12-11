import Foundation
import PullwatchCore
import PullwatchGitHub
import PullwatchProviders
import PullwatchStore

/// Wat de modellen gebruiken maar geen view leest: de opslag, de Keychain, de poll-engine, de
/// meldingen en het netwerk. Eén keer gemaakt door `AppModel`, en niet `@Observable`: niets
/// hierin hoort een view opnieuw te laten tekenen.
final class AppServices {
    let configStore: JSONFileStore<AppConfig>
    /// De database (`pullwatch.sqlite`) met de geschiedenis, de branches, de stand van de
    /// poll-engine en de versiechecks.
    let stores: DataStores
    // Na een korte rust buiten de main thread bewaard; de database schrijft alleen wat veranderde.
    let historyStore: DeferredStore<History>
    let branchStore: DeferredStore<BranchLog>
    let legacyRecentStore: JSONFileStore<RecentList>
    let versionStore: DeferredStore<VersionReport>
    let versionHistoryStore: any PersistentStore<VersionHistory>
    let secrets = SecretStores.shared
    let engine: PollEngine
    let notifier = Notifier.shared
    /// De Pullwatch GitHub App uit de xcconfig; niet ingesteld = geen "Inloggen met GitHub".
    let gitHubApp = GitHubAppConfig.main

    /// `defaults` bepaalt de datamap (`-PullwatchDataDirectory`, `AppPaths`); een test geeft een
    /// eigen suite mee, zodat hij de instellingen van de app niet aanraakt.
    init(defaults: UserDefaults = .standard) {
        func file(_ name: String) -> URL { AppPaths.file(name, defaults: defaults) }
        configStore = JSONFileStore(url: file("config.json"))
        stores = Self.openStores(defaults: defaults)
        historyStore = DeferredStore(store: stores.history)
        branchStore = DeferredStore(store: stores.branches)
        legacyRecentStore = JSONFileStore(url: file("recent.json"))
        versionStore = DeferredStore(store: stores.versions)
        versionHistoryStore = stores.versionHistory
        engine = PollEngine(makeProvider: { ProviderFactory.make($0, http: AppModel.networking) }, store: stores.seen)
    }

    /// De database in de datamap. Als testhost zonder eigen datamap in het geheugen: een test
    /// mag de echte geschiedenis nooit openen, laat staan de JSON-bestanden ervan overnemen.
    private static func openStores(defaults: UserDefaults) -> DataStores {
        if AppModel.isTestHost, defaults === UserDefaults.standard, let stores = try? DataStores.inMemory() {
            return stores
        }
        return DataStores.open(directory: AppPaths.directory(defaults: defaults))
    }

    /// Schrijft wat nog op de rustperiode wacht meteen weg: bij afsluiten.
    func flushStores() {
        historyStore.flush()
        branchStore.flush()
        versionStore.flush()
    }

    var http: any HTTPClient { AppModel.networking }

    /// Een provider voor een account, via het netwerk van de app.
    func provider(for account: Account, pat: String? = nil) -> any PRProvider {
        ProviderFactory.make(account, pat: pat, secrets: secrets, http: http, gitHubApp: gitHubApp)
    }

    /// Een versiecheck via het netwerk van de app, met de metadata en de eigen packages uit het
    /// vorige rapport. Bronnen in `disabledSources` (Instellingen, Bronnen) vraagt hij niets.
    func versionChecker(previous: VersionReport?, disabledSources: Set<DataSourceID>, accounts: [Account]) -> VersionChecker {
        VersionChecker(
            makeProvider: { ProviderFactory.make($0, http: AppModel.networking) }, http: AppModel.networking,
            metadataCache: previous?.packageMetadata ?? [:], disabledSources: disabledSources,
            publishedPackages: previous?.publishedPackages ?? [], accounts: accounts
        )
    }
}
