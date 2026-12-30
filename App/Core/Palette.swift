import Foundation

/// The colours of one theme. Only colours differ between themes, never the layout.
struct Palette: Identifiable, Equatable {
    var id: String
    var name: String
    /// Behind everything, on cards and rows, and on what is chosen or not in use.
    var ink: UInt32
    var panel: UInt32
    var raised: UInt32
    var line: UInt32
    var dim: UInt32
    /// Icons and small text in the theme's own colour.
    var accent: UInt32
    /// Filled buttons, from top to bottom, and the text on them.
    var fill: UInt32
    var fillEnd: UInt32
    var on: UInt32 = 0xFFFFFF
    /// Boxes on the source rows, with white text.
    var box: UInt32
    /// Switches, whose knob is white.
    var control: UInt32
    var gray = false

    static let all: [Palette] = [
        Palette(id: "sync", name: "Sync", ink: 0x000000, panel: 0x161616, raised: 0x434345, line: 0x2B2B2B, dim: 0xA6A6A6, accent: 0xE3263A, fill: 0xF0384C, fillEnd: 0xC81B30, box: 0xE3263A, control: 0xE3263A),
        Palette(id: "oled", name: "Dark OLED", ink: 0x000000, panel: 0x101010, raised: 0x3C3C3C, line: 0x262626, dim: 0xA0A0A0, accent: 0xFFFFFF, fill: 0xFFFFFF, fillEnd: 0xD6D6D6, on: 0x000000, box: 0x2C2C2C, control: 0x8C8C8C, gray: true),
        Palette(id: "netflix", name: "Netflix", ink: 0x141414, panel: 0x232323, raised: 0x4D4D4D, line: 0x383838, dim: 0xB3B3B3, accent: 0xF6121D, fill: 0xE50914, fillEnd: 0xB20710, box: 0xC40812, control: 0xE50914),
        Palette(id: "disney", name: "Disney+", ink: 0x040B1E, panel: 0x101B38, raised: 0x2C3C66, line: 0x22305A, dim: 0xA5B1CE, accent: 0x3CC4DC, fill: 0x137C9C, fillEnd: 0x113CCF, box: 0x0E6A88, control: 0x1C9DBB),
        Palette(id: "hulu", name: "Hulu", ink: 0x040405, panel: 0x12201E, raised: 0x2E423F, line: 0x23332F, dim: 0xA3B3AE, accent: 0x1CE783, fill: 0x1CE783, fillEnd: 0x12C76D, on: 0x040405, box: 0x0B7645, control: 0x14B866),
        Palette(id: "hbomax", name: "HBO Max", ink: 0x0C0818, panel: 0x1D1532, raised: 0x41335F, line: 0x32284C, dim: 0xB1A8C8, accent: 0x9E86FF, fill: 0x7A55F0, fillEnd: 0x5126C4, box: 0x5E37CC, control: 0x7A55F0),
        Palette(id: "paramount", name: "Paramount+", ink: 0x040F3A, panel: 0x0C1F63, raised: 0x2A4497, line: 0x1C3484, dim: 0xAFBEE8, accent: 0x5CA0FF, fill: 0x0A6CFF, fillEnd: 0x0046C8, box: 0x0052D6, control: 0x2A7BFF),
    ]
    static func named(_ id: String) -> Palette { all.first { $0.id == id } ?? all[0] }
}
