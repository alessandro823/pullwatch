import PullwatchCore
import SwiftUI

/// Het teken van een soort melding als bijlage als er geen profielfoto is: de Octicon van de PR
/// zoals in de lijsten, of een SF Symbol, in de kleur van de soort.
nonisolated enum NotificationGlyph: Hashable, Sendable, CaseIterable {
    case pullRequest, merged, checksFailed, leftQueue, reviewComment, approved, changesRequested, readyToComplete, release, tag, vulnerability, securityAlert, packageUpdate, publishedPackage
    /// Auto-merge of auto-complete ging uit zonder merge: geen rij, dus niet in de kleur van Queued.
    case autoMergeOff

    init?(kind: NotificationKind) {
        switch kind {
        case .pullRequest: self = .pullRequest
        case .merged: self = .merged
        case .checksFailed: self = .checksFailed
        case .leftQueue: self = .leftQueue
        case .reviewComment: self = .reviewComment
        case .approved: self = .approved
        case .changesRequested: self = .changesRequested
        case .readyToComplete: self = .readyToComplete
        case .release: self = .release
        case .tag: self = .tag
        case .vulnerability: self = .vulnerability
        case .securityAlert: self = .securityAlert
        case .packageUpdate: self = .packageUpdate
        case .publishedPackage: self = .publishedPackage
        // Het icoon van Pullwatch staat er al; een tweede plaatje zegt niets.
        case .appUpdate, .account, .agent: return nil
        }
    }

    var glyph: Glyph {
        switch self {
        case .pullRequest: PRStatus.open.glyph
        case .merged: PRStatus.merged.glyph
        case .checksFailed: CheckState.failed.glyph
        // Terug uit de rij: de pijl terug, in de kleur van Queued.
        case .leftQueue, .autoMergeOff: .system("arrow.uturn.backward.circle.fill")
        case .reviewComment: .system("text.bubble.fill")
        case .approved: .system("hand.thumbsup.fill")
        case .changesRequested: .system("exclamationmark.bubble.fill")
        case .readyToComplete: .system("checkmark.seal.fill")
        case .release: .system("shippingbox.fill")
        case .tag: ItemKind.tag.glyph
        case .vulnerability: .system("exclamationmark.shield.fill")
        case .securityAlert: .system("shield.lefthalf.filled")
        case .packageUpdate: .system("arrow.up.circle.fill")
        case .publishedPackage: .system("shippingbox.and.arrow.backward.fill")
        }
    }

    var color: Color {
        switch self {
        case .pullRequest: PRStatus.open.color
        case .merged: PRStatus.merged.color
        case .checksFailed: CheckState.failed.color
        case .leftQueue: PRStatus.queued.color
        // De lijsten tonen zo'n PR als open, dus de kleur van open.
        case .autoMergeOff: PRStatus.open.color
        case .reviewComment: .accentColor
        case .approved, .readyToComplete: .green
        case .changesRequested: .orange
        case .release, .tag: ItemKind.tag.color
        case .vulnerability: .red
        case .securityAlert: .orange
        case .packageUpdate: .blue
        case .publishedPackage: .indigo
        }
    }

    @MainActor var view: some View {
        glyph.image
            .resizable()
            .scaledToFit()
            .foregroundStyle(color)
            .padding(10)
            .frame(width: 64, height: 64)
            .background(color.opacity(0.15), in: .rect(cornerRadius: 14))
    }
}
