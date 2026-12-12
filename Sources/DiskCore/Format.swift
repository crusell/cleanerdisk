import Foundation

public enum Format {
    /// Sizes in Finder's units (decimal).
    public static func bytes(_ count: UInt64, locale: Locale = .current) -> String {
        Int64(clamping: count).formatted(.byteCount(style: .file).locale(locale))
    }

    /// A part of a whole in whole per cent; "<1%" and ">99%" rather than rounding to none or all of it.
    public static func percent(_ part: UInt64, of whole: UInt64) -> String {
        guard whole > 0 else { return "0%" }
        let value = Double(part) / Double(whole) * 100
        if part > 0, value < 0.5 { return "<1%" }
        if part < whole, value >= 99.5 { return ">99%" }
        return "\(Int(value.rounded()))%"
    }
}
