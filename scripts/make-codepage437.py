#!/usr/bin/env python3
"""Generate Sources/ZIP/CodePage437.swift from Python's cp437 codec.

Run once to refresh the table; the output is committed.
"""
import os

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "..", "Sources", "ZIP", "CodePage437.swift")


def swift_string(ch: str) -> str:
    return '"' + ch.replace("\\", "\\\\").replace('"', '\\"') + '"'


def main() -> None:
    chars = [bytes([b]).decode("cp437") for b in range(0x80, 0x100)]
    out = []
    out.append("/// The MS-DOS code page 437 character set (APPNOTE 4.4.2.2 and 4.6.13),")
    out.append("/// used for file names when flag bit 11 is not set.")
    out.append("///")
    out.append("/// Indices 0x00-0x7F are ASCII. Indices 0x80-0xFF map to the code page")
    out.append("/// 437 characters below; the table was generated from the reference")
    out.append("/// implementation and verified byte for byte.")
    out.append("enum CodePage437 {")
    out.append("    /// The characters for indices 0x80-0xFF.")
    out.append("    static let high: [Unicode.Scalar] = [")
    for i in range(0, 128, 8):
        row = chars[i:i + 8]
        comma = "," if i + 8 < 128 else ""
        out.append("        " + ", ".join(swift_string(c) for c in row) + comma)
    out.append("    ]")
    out.append("")
    out.append("    /// Decode one byte to its code page 437 scalar.")
    out.append("    static func scalar(_ byte: UInt8) -> Unicode.Scalar {")
    out.append("        if byte < 0x80 {")
    out.append("            return Unicode.Scalar(byte)")
    out.append("        }")
    out.append("        return high[Int(byte) - 0x80]")
    out.append("    }")
    out.append("")
    out.append("    /// Decode a whole name.")
    out.append("    static func decode(_ data: [UInt8]) -> String {")
    out.append("        var out = String()")
    out.append("        out.unicodeScalars.reserveCapacity(data.count)")
    out.append("        for byte in data {")
    out.append("            out.unicodeScalars.append(scalar(byte))")
    out.append("        }")
    out.append("        return out")
    out.append("    }")
    out.append("}")
    with open(OUT, "w") as f:
        f.write("\n".join(out) + "\n")
    print(f"wrote {OUT} with {len(chars)} high characters")


if __name__ == "__main__":
    main()
