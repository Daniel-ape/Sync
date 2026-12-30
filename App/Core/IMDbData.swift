import Foundation

/// IMDb's own free data files, for personal use. Fetched straight from IMDb and kept only on this device.
/// https://developer.imdb.com/non-commercial-datasets
enum IMDbData {
    static let address = "https://datasets.imdbws.com/title.ratings.tsv.gz"
    static let credit = "Information courtesy of IMDb (https://www.imdb.com). Used with permission."

    /// One title takes 9 bytes: number (4), votes (4), rating times ten (1). Sorted by number.
    private static let width = 9

    /// Titles with very few votes are left out. That is most of them, and nobody misses their score.
    static func pack(_ text: Data, least: UInt32 = 25) -> Data {
        var rows: [(UInt32, UInt32, UInt8)] = []
        text.withUnsafeBytes { (b: UnsafeRawBufferPointer) in
            var i = 0
            let n = b.count
            while i < n {
                var id: UInt32 = 0, votes: UInt32 = 0, rating: UInt32 = 0, column = 0, digits = 0, whole = true, good = true
                if n - i > 2, b[i] == 116, b[i + 1] == 116 { i += 2 } else { good = false }
                while i < n, b[i] != 10 {
                    let c = b[i]
                    i += 1
                    if c == 9 { column += 1; continue }
                    if c == 13 { continue }
                    if c == 46, column == 1 { whole = false; continue }
                    guard c >= 48, c <= 57 else { good = false; continue }
                    let d = UInt32(c - 48)
                    switch column {
                    case 0: id = id &* 10 &+ d
                    case 1: if whole { rating = rating &* 10 &+ d } else if digits == 0 { rating = rating &* 10 &+ d; digits = 1 }
                    case 2: votes = votes &* 10 &+ d
                    default: break
                    }
                }
                i += 1
                if digits == 0 { rating = rating &* 10 }
                if good, column >= 2, votes >= least, rating > 0, rating <= 100 { rows.append((id, votes, UInt8(rating))) }
            }
        }
        // The file is sorted as text, where tt10000000 comes before tt9999999.
        rows.sort { $0.0 < $1.0 }
        var out = Data(capacity: rows.count * width)
        for r in rows {
            for shift: UInt32 in [0, 8, 16, 24] { out.append(UInt8(truncatingIfNeeded: r.0 >> shift)) }
            for shift: UInt32 in [0, 8, 16, 24] { out.append(UInt8(truncatingIfNeeded: r.1 >> shift)) }
            out.append(r.2)
        }
        return out
    }

    static func find(_ id: String, in data: Data) -> (rating: Double, votes: Int)? {
        guard id.hasPrefix("tt"), let wanted = UInt32(id.dropFirst(2)) else { return nil }
        return data.withUnsafeBytes { (b: UnsafeRawBufferPointer) in
            func number(_ at: Int) -> UInt32 { UInt32(b[at]) | UInt32(b[at + 1]) << 8 | UInt32(b[at + 2]) << 16 | UInt32(b[at + 3]) << 24 }
            var low = 0, high = b.count / width
            while low < high {
                let middle = (low + high) / 2, at = middle * width, here = number(at)
                if here == wanted { return (Double(b[at + 8]) / 10, Int(number(at + 4))) }
                if here < wanted { low = middle + 1 } else { high = middle }
            }
            return nil
        }
    }

    /// 940, 12K, 1.3M
    static func short(_ n: Int) -> String {
        if n < 1000 { return "\(n)" }
        if n < 999_500 { return "\(Int((Double(n) / 1000).rounded()))K" }
        return String(format: "%.1fM", Double(n) / 1_000_000)
    }

    /// Where the packed data starts after the header of a gzip file. nil when it is not one.
    static func gzipStart(_ d: Data) -> Int? {
        let b = [UInt8](d.prefix(4096))
        guard b.count > 18, b[0] == 0x1f, b[1] == 0x8b, b[2] == 8 else { return nil }
        let flags = b[3]
        var i = 10
        if flags & 4 != 0 { i += 2 + Int(b[10]) + Int(b[11]) << 8 }
        for flag: UInt8 in [8, 16] where flags & flag != 0 {
            while i < b.count, b[i] != 0 { i += 1 }
            i += 1
        }
        if flags & 2 != 0 { i += 2 }
        return i < b.count ? i : nil
    }
}
