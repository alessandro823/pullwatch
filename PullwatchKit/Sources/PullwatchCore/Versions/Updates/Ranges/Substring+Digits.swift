/// Getallen vooraan zonder regex: een regex-literal wordt bij elke aanroep opnieuw gebouwd, en
/// de bereiken lezen bij het opstarten tienduizenden versies.
extension Substring {
    /// De ASCII-cijfers vooraan ("12" van "12.3"); leeg zonder cijfer vooraan.
    var leadingDigits: Substring {
        prefix { $0.isASCII && $0.isNumber }
    }

    /// "1.2.3" vooraan: cijfers, dan nul of meer keer een punt met cijfers. Een punt zonder
    /// cijfers erna hoort er niet bij ("1." geeft "1"). Leeg zonder cijfer vooraan.
    var leadingDottedDigits: Substring {
        var end = leadingDigits.endIndex
        guard end != startIndex else { return self[startIndex..<startIndex] }
        while end != endIndex, self[end] == "." {
            let digits = self[index(after: end)...].leadingDigits
            guard !digits.isEmpty else { break }
            end = digits.endIndex
        }
        return self[startIndex..<end]
    }
}
