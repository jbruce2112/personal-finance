import Foundation
import Observation

/// Whether dollar amounts and share counts are hidden, so a screenshot can be shared. This phone remembers it.
/// `Money` reads `isHidden`, so a view that formats an amount in `body` notices and redraws when it changes.
// Unchecked, because only the main thread changes it, from the eye button.
@Observable final class Privacy: @unchecked Sendable {
    static let shared = Privacy()
    var isHidden = UserDefaults.standard.bool(forKey: "hidden") {
        didSet { UserDefaults.standard.set(isHidden, forKey: "hidden") }
    }
}
