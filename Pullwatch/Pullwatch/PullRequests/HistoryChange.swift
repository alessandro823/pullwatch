/// Wat er aan de geschiedenis veranderde. Alleen de gelezen-status raakt de repo-samenvattingen
/// niet, dus dan hoeven alleen de tellers opnieuw.
enum HistoryChange: Equatable {
    /// Items erbij, eraf of bijgewerkt.
    case items
    /// Alleen gelezen of ongelezen.
    case readState
}
