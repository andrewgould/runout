import Foundation

enum TrackExportStatus: Equatable {
    case queued
    case exporting
    case done(URL)
    case skipped(URL)
    case failed(String)
}

/// Coordinates a batch export behind Screen 4 (docs/UI_SPEC.md). A failed track never blocks
/// the rest of the batch — see docs/FEATURES.md §4.
@MainActor
final class ExportSession: ObservableObject {
    @Published private(set) var destinationFolder: URL
    @Published var fileNameTemplate: String = FileNameTemplate.defaultTemplate
    @Published var overwriteBehavior: OverwriteBehavior = .appendNumber
    /// Short fade-in/out at each track's start/end (docs/FEATURES.md §2) — a second line of
    /// defense against clicks at cut points, independent of zero-crossing snapping in the editor.
    @Published var fadeDurationMilliseconds: Double = 10
    /// Optional, off by default (docs/ROADMAP.md M10) — a small declick pass over the whole
    /// track, distinct from the boundary fades above.
    @Published var declickEnabled: Bool = false
    @Published private(set) var statuses: [UUID: TrackExportStatus] = [:]
    @Published private(set) var isExporting = false
    @Published private(set) var errorMessage: String?

    let recordingURL: URL
    let bitDepth: Int
    let tracks: [Track]
    let albumMetadata: AlbumMetadata
    let coverArtURL: URL?
    /// The folder picked by the user that access is currently held for, if any.
    private var accessedFolder: URL?

    init(recordingURL: URL, bitDepth: Int, tracks: [Track], albumMetadata: AlbumMetadata, coverArtURL: URL?) {
        self.recordingURL = recordingURL
        self.bitDepth = bitDepth
        self.tracks = tracks
        self.albumMetadata = albumMetadata
        self.coverArtURL = coverArtURL

        self.destinationFolder = Self.defaultDestination(albumTitle: albumMetadata.albumTitle)

        for track in tracks { statuses[track.id] = .queued }
    }

    deinit {
        accessedFolder?.stopAccessingSecurityScopedResource()
    }

    /// Somewhere the user can find without having chosen it. On iPad that's this app's own folder
    /// in Files: every other directory in the container is invisible to them. On the Mac it's the
    /// Music folder, which the sandbox only allows because of the assets.music entitlement.
    static func defaultDestination(albumTitle: String) -> URL {
        #if os(iOS)
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Exports", isDirectory: true)
        #else
        // Resolved, because in the sandbox this is a link inside the app's container.
        let base = FileManager.default.urls(for: .musicDirectory, in: .userDomainMask)[0]
            .resolvingSymlinksInPath()
            .appendingPathComponent("Runout", isDirectory: true)
        #endif
        let folderName = FileNameTemplate.sanitizeForFilesystem(albumTitle.isEmpty ? "Untitled Album" : albumTitle)
        return base.appendingPathComponent(folderName, isDirectory: true)
    }

    /// Export to a folder from the system picker. Access to one outside the app's container has to
    /// be asked for, and held for as long as it might be written to.
    func chooseDestination(_ folder: URL) {
        // A running export is still writing to the current folder, so its access has to stay.
        guard !isExporting else { return }
        accessedFolder?.stopAccessingSecurityScopedResource()
        accessedFolder = folder.startAccessingSecurityScopedResource() ? folder : nil
        destinationFolder = folder
    }

    /// `destinationFolder` as shown to the user. A container path means nothing on an iPad, so
    /// there it's named the way Files shows it.
    var destinationDescription: String {
        #if os(iOS)
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].path
        guard destinationFolder.path.hasPrefix(documents) else { return destinationFolder.lastPathComponent }
        return "On My iPad/Runout" + destinationFolder.path.dropFirst(documents.count)
        #else
        return destinationFolder.path
        #endif
    }

    func status(for track: Track) -> TrackExportStatus {
        statuses[track.id] ?? .queued
    }

    var completedCount: Int {
        statuses.values.filter {
            switch $0 {
            case .done, .skipped, .failed: return true
            case .queued, .exporting: return false
            }
        }.count
    }

    func exportAll() async {
        guard !isExporting else { return }
        isExporting = true
        defer { isExporting = false }

        do {
            try FileManager.default.createDirectory(at: destinationFolder, withIntermediateDirectories: true)
            errorMessage = nil
        } catch {
            errorMessage = "Couldn't create the destination folder: \(error.localizedDescription)"
            return
        }

        for track in tracks {
            statuses[track.id] = .exporting
            let recordingURL = recordingURL
            let album = albumMetadata
            let coverArtURL = coverArtURL
            let destinationFolder = destinationFolder
            let template = fileNameTemplate
            let behavior = overwriteBehavior
            let bitDepth = bitDepth
            let fadeDurationSeconds = fadeDurationMilliseconds / 1000
            let declickEnabled = declickEnabled
            let trackTotal = tracks.filter { $0.discNumber == track.discNumber }.count

            do {
                // Export is blocking file I/O — run it off the main thread so the UI (including
                // other tracks' progress) doesn't stall for the duration of one track's export.
                let outcome = try await Task.detached(priority: .userInitiated) {
                    try ExportPipeline.exportTrack(
                        track,
                        from: recordingURL,
                        album: album,
                        coverArtURL: coverArtURL,
                        to: destinationFolder,
                        fileNameTemplate: template,
                        overwriteBehavior: behavior,
                        bitDepth: bitDepth,
                        fadeDurationSeconds: fadeDurationSeconds,
                        declickEnabled: declickEnabled,
                        trackTotal: trackTotal
                    )
                }.value
                switch outcome {
                case .exported(let url): statuses[track.id] = .done(url)
                case .skipped(let url): statuses[track.id] = .skipped(url)
                }
            } catch {
                statuses[track.id] = .failed(error.localizedDescription)
            }
        }
    }
}
