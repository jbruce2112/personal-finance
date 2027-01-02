import XCTest
@testable import FinanceCore

final class AppIconTests: XCTestCase {
    func testStandardIconHasNoAlternateName() {
        XCTAssertNil(AppIcon.standard.alternateName)
        XCTAssertEqual(AppIcon.allCases.first, .standard)
    }

    func testEveryIconIsFoundAgainByItsName() {
        for icon in AppIcon.allCases { XCTAssertEqual(AppIcon(stored: icon.alternateName), icon) }
        for name in [nil, "", "cairn-squirrel", "gone"] { XCTAssertEqual(AppIcon(stored: name), .standard) }
    }

    /// A missing picture would only show as a gap in Settings, and a missing icon as an error when it's picked.
    func testEveryIconHasItsPictures() throws {
        let ios = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let project = try String(contentsOf: ios.appending(path: "Finance.xcodeproj/project.pbxproj"), encoding: .utf8)
        let listed = project.components(separatedBy: "ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES = \"").dropFirst().map { $0.prefix { $0 != "\"" }.split(separator: " ").map(String.init).sorted() }
        let names = AppIcon.allCases.compactMap(\.alternateName).sorted()
        XCTAssertEqual(listed, [names, names])
        for icon in AppIcon.allCases {
            for file in ["Shared/Icons.xcassets/\(icon.image).imageset/icon.png", "Finance/Assets.xcassets/\(icon.alternateName ?? "AppIcon").appiconset/icon.png", "../web/public/icons/\(icon.rawValue).svg"] where !file.hasPrefix("..") || FileManager.default.fileExists(atPath: ios.appending(path: "../web").path) {
                XCTAssertTrue(FileManager.default.fileExists(atPath: ios.appending(path: file).path), file)
            }
        }
    }
}
