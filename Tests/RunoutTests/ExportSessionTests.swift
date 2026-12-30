import Combine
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

    func testTheDestinationCannotChangeDuringAnExport() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        // The recording doesn't exist, so the track fails, but the batch still runs to the end.
        let session = ExportSession(
            recordingURL: folder.appendingPathComponent("missing.flac"),
            bitDepth: 16,
            tracks: [Track(sideID: UUID(), startSample: 0, endSample: 10, title: "One", trackNumber: 1)],
            albumMetadata: AlbumMetadata(),
            coverArtURL: nil
        )
        session.chooseDestination(folder)

        // Called synchronously as the track starts, so the batch can't have finished by then.
        var destinationDuringExport: URL?
        let observation = session.$statuses.sink { statuses in
            guard statuses.values.contains(.exporting) else { return }
            session.chooseDestination(FileManager.default.temporaryDirectory)
            destinationDuringExport = session.destinationFolder
        }
        await session.exportAll()
        observation.cancel()
        XCTAssertEqual(destinationDuringExport, folder)

        session.chooseDestination(FileManager.default.temporaryDirectory)
        XCTAssertEqual(session.destinationFolder, FileManager.default.temporaryDirectory)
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
