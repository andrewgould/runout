import XCTest
@testable import Runout

@MainActor
final class ExportSessionTests: XCTestCase {
    func testDefaultDestinationIsAnAlbumFolderInTheMusicFolder() {
        let music = FileManager.default.urls(for: .musicDirectory, in: .userDomainMask)[0].resolvingSymlinksInPath()
        XCTAssertEqual(
            ExportSession.defaultDestination(albumTitle: "Slow Horizon").path,
            music.appendingPathComponent("Runout/Slow Horizon").path
        )
        XCTAssertEqual(ExportSession.defaultDestination(albumTitle: "").lastPathComponent, "Untitled Album")
    }

    func testAnAlbumTitleWithASlashStaysOneFolder() {
        let folder = ExportSession.defaultDestination(albumTitle: "One/Two")
        XCTAssertEqual(folder.deletingLastPathComponent().lastPathComponent, "Runout")
    }

    /// Without this the default destination is refused by the sandbox and every export fails. Unit
    /// tests run unsandboxed, so they can't see that happen.
    func testTheMacAppMayWriteToTheMusicFolder() throws {
        let entitlements = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Platform/macOS/Runout.entitlements")
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: entitlements), format: nil) as? [String: Any])
        XCTAssertEqual(plist["com.apple.security.assets.music.read-write"] as? Bool, true)
    }
}
