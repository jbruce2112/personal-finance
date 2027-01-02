/// The colors to choose from in Settings. The raw value is the server's name for it.
enum AppColor: String, CaseIterable, Identifiable {
    case blue, teal, green, purple, pink
    var id: Self { self }
    var label: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    /// For money going out. Green and teal would look like money coming in, so there it's blue.
    var spend: AppColor { self == .green || self == .teal ? .blue : self }
}

struct ColorChoice: Codable {
    /// Missing on an older server. A newer one may know colors this app doesn't.
    let color: String?
    var known: AppColor? { color.flatMap(AppColor.init(rawValue:)) }
}
