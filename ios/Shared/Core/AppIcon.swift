/// The icons to choose from in Settings. Each device keeps its own. The raw value names its pictures: `icon-…` in Icons.xcassets, and the iPhone's alternate icon.
enum AppIcon: String, CaseIterable, Identifiable {
    case cairnSquirrel = "cairn-squirrel", fullCheeks = "full-cheeks", soundAsleep = "sound-asleep", headfirst, lookout
    case onTheMove = "on-the-move", rower, dock, cairnBird = "cairn-bird"

    /// The one the apps are built with.
    static let standard = cairnSquirrel
    var id: Self { self }
    /// Such as "Squirrel on the cairn". The web app's ICONS has the same names.
    var label: String {
        switch self {
        case .cairnSquirrel: "Squirrel on the cairn"
        case .fullCheeks: "Full cheeks"
        case .soundAsleep: "Sound asleep"
        case .headfirst: "Headfirst"
        case .lookout: "Lookout"
        case .onTheMove: "On the move"
        case .rower: "Rower"
        case .dock: "Dock"
        case .cairnBird: "Bird on the cairn"
        }
    }
    var image: String { "icon-\(rawValue)" }

    /// What iOS calls it. The standard icon has no name there.
    var alternateName: String? { self == .standard ? nil : rawValue }
    /// A name this app doesn't know, or none, is the standard icon.
    init(stored name: String?) { self = name.flatMap(Self.init(rawValue:)) ?? .standard }
}
