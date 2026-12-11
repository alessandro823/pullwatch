/// Het deel van een lange lijst dat een `Table` krijgt: eerst één pagina, en een pagina meer
/// zodra een van de laatste rijen in beeld komt. SwiftUI houdt per rij en per eerdere stand van
/// de lijst een kopie van de hele array vast; met duizenden PR's liep dat in de honderden
/// megabytes. Zoeken, sorteren en "alles gelezen" gaan over `all`, de tabel toont `shown`.
struct TablePage<Row: Identifiable> {
    /// Ruim meer dan een scherm vol, zodat doorscrollen niet op elke rij wacht.
    static var size: Int { 200 }
    /// Zoveel rijen voor het einde komt de volgende pagina erbij.
    static var margin: Int { 40 }

    private(set) var all: [Row] = []
    private(set) var shown: [Row] = []
    private var limit = size

    /// Nieuwe rijen. `fromTop` (een andere zoekopdracht of volgorde) begint weer bij één pagina;
    /// zonder (de geschiedenis veranderde) blijft wat al geladen was in beeld.
    mutating func show(_ rows: [Row], fromTop: Bool) {
        all = rows
        if fromTop { limit = Self.size }
        shown = Array(rows.prefix(limit))
    }

    /// Een rij kwam in beeld: is het een van de laatste, dan komt de volgende pagina erbij.
    mutating func rowAppeared(_ id: Row.ID) {
        guard shown.count < all.count, shown.suffix(Self.margin).contains(where: { $0.id == id }) else { return }
        limit = shown.count + Self.size
        shown = Array(all.prefix(limit))
    }
}
