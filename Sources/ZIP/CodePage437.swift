/// The MS-DOS code page 437 character set (APPNOTE 4.4.2.2 and 4.6.13),
/// used for file names when flag bit 11 is not set.
///
/// Indices 0x00-0x7F are ASCII. Indices 0x80-0xFF map to the code page
/// 437 characters below; the table was generated from the reference
/// implementation and verified byte for byte.
enum CodePage437 {
    /// The characters for indices 0x80-0xFF.
    static let high: [Unicode.Scalar] = [
        "Ç", "ü", "é", "â", "ä", "à", "å", "ç",
        "ê", "ë", "è", "ï", "î", "ì", "Ä", "Å",
        "É", "æ", "Æ", "ô", "ö", "ò", "û", "ù",
        "ÿ", "Ö", "Ü", "¢", "£", "¥", "₧", "ƒ",
        "á", "í", "ó", "ú", "ñ", "Ñ", "ª", "º",
        "¿", "⌐", "¬", "½", "¼", "¡", "«", "»",
        "░", "▒", "▓", "│", "┤", "╡", "╢", "╖",
        "╕", "╣", "║", "╗", "╝", "╜", "╛", "┐",
        "└", "┴", "┬", "├", "─", "┼", "╞", "╟",
        "╚", "╔", "╩", "╦", "╠", "═", "╬", "╧",
        "╨", "╤", "╥", "╙", "╘", "╒", "╓", "╫",
        "╪", "┘", "┌", "█", "▄", "▌", "▐", "▀",
        "α", "ß", "Γ", "π", "Σ", "σ", "µ", "τ",
        "Φ", "Θ", "Ω", "δ", "∞", "φ", "ε", "∩",
        "≡", "±", "≥", "≤", "⌠", "⌡", "÷", "≈",
        "°", "∙", "·", "√", "ⁿ", "²", "■", " "
    ]

    /// Decode one byte to its code page 437 scalar.
    static func scalar(_ byte: UInt8) -> Unicode.Scalar {
        if byte < 0x80 {
            return Unicode.Scalar(byte)
        }
        return high[Int(byte) - 0x80]
    }

    /// Decode a whole name.
    static func decode(_ data: [UInt8]) -> String {
        var out = String()
        out.unicodeScalars.reserveCapacity(data.count)
        for byte in data {
            out.unicodeScalars.append(scalar(byte))
        }
        return out
    }
}
