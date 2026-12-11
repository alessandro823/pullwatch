import SwiftUI

/// De inhoud van een venster, alleen zolang het open is. SwiftUI houdt een gesloten `Window` vast
/// met alles wat het toonde, zodat het snel terugkomt; voor het hoofdvenster is dat een rij-object
/// per PR in de tabel en elke opengeklapte repo-pagina, honderden MB's na een dag (#270). Zo komt
/// dat vrij bij sluiten en wordt het bij openen opnieuw opgebouwd. Wat bewaard moet blijven
/// (onderdeel, pad, filters) staat in `AppRouter` en `@SceneStorage`, niet in de weergave.
struct ReleasedWhenClosed<Content: View>: View {
    /// Zo groot als de inhoud minstens is, zodat het venster bij openen niet eerst krimpt.
    let minWidth: CGFloat
    let minHeight: CGFloat
    @ViewBuilder let content: () -> Content

    @State private var isOpen = true

    var body: some View {
        if isOpen {
            content()
                .onDisappear { isOpen = false }
        } else {
            Color.clear
                .frame(minWidth: minWidth, minHeight: minHeight)
                .onAppear { isOpen = true }
        }
    }
}
