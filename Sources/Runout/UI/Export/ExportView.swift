import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

/// Screen 4 — see docs/UI_SPEC.md and assets/mockups/04-export.png.
struct ExportView: View {
    @ObservedObject var document: RunoutDocument
    let sideID: UUID?

    /// Created by `load`, never while the view is being drawn: creating a `MetadataSession` can
    /// write to the document, which would draw this view again.
    private struct Loaded {
        let sideID: UUID
        let metadata: MetadataSession
        let session: ExportSession
    }

    @State private var loaded: Loaded?
    @State private var errorMessage: String?

    var body: some View {
        Group {
            if let sideID, let side = document.project.sides.first(where: { $0.id == sideID }) {
                if let loaded, loaded.sideID == sideID {
                    ExportWorkspaceView(metadata: loaded.metadata, session: loaded.session)
                } else if let errorMessage {
                    PlaceholderScreen(title: "Couldn't Load Recording", systemImage: "exclamationmark.triangle", message: errorMessage)
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .task(id: sideID) { await load(for: side) }
                }
            } else {
                PlaceholderScreen(
                    title: "Export",
                    systemImage: "square.and.arrow.up",
                    message: "Record, split, and tag something first."
                )
            }
        }
    }

    private func load(for side: RecordingSide) async {
        do {
            let fileURL = try document.materializedFileURL(forRelativePath: side.masterFileRelativePath)
            let (length, depth) = try await Task.detached(priority: .userInitiated) { () -> (Int64, Int) in
                let file = try AVAudioFile(forReading: fileURL)
                // AVLinearPCMBitDepthKey is absent from fileFormat.settings for FLAC sources in
                // practice — read the real value from STREAMINFO instead, so a 16-bit recording
                // can't silently be relabeled (and exported) as 24-bit. See
                // docs/IMPROVEMENT_PLAN.md P3.
                let depth = try FlacMetadataWriter.readBitDepth(ofFileAt: fileURL)
                return (file.length, depth)
            }.value
            let metadata = MetadataSession(document: document, sideID: side.id, totalSampleCount: length)
            let session = ExportSession(
                recordingURL: fileURL,
                bitDepth: depth,
                tracks: metadata.tracks,
                albumMetadata: metadata.albumMetadata,
                coverArtURL: metadata.coverArtURL
            )
            loaded = Loaded(sideID: side.id, metadata: metadata, session: session)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct ExportWorkspaceView: View {
    @ObservedObject var metadata: MetadataSession
    @ObservedObject var session: ExportSession
    @State private var isChoosingDestination = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Export — \(metadata.albumMetadata.albumTitle.isEmpty ? "Untitled Album" : metadata.albumMetadata.albumTitle)")
                .font(.title2.bold())

            destinationRow
            templateRow
            formatSummary
            audioPolishRow

            trackTable

            if let error = session.errorMessage {
                Label(error, systemImage: "xmark.octagon.fill")
                    .foregroundStyle(.red)
                    .font(.footnote)
            }

            footer
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .fileImporter(isPresented: $isChoosingDestination, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result {
                session.chooseDestination(url)
            }
        }
    }

    private var destinationRow: some View {
        HStack {
            Text("Destination:")
                .foregroundStyle(.secondary)
            Text(session.destinationDescription)
                .font(.system(.body, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
            Button("Choose…") { isChoosingDestination = true }
                .disabled(session.isExporting)
        }
    }

    private var templateRow: some View {
        HStack {
            Text("Filename:")
                .foregroundStyle(.secondary)
            TextField("Template", text: $session.fileNameTemplate)
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))
                .frame(maxWidth: 320)

            Picker("If a file already exists", selection: $session.overwriteBehavior) {
                Text("Skip").tag(OverwriteBehavior.skip)
                Text("Overwrite").tag(OverwriteBehavior.overwrite)
                Text("Append Number").tag(OverwriteBehavior.appendNumber)
            }
            .frame(maxWidth: 260)
        }
    }

    private var formatSummary: some View {
        // Not "no re-encode": the slice is decoded and losslessly re-encoded, and a fade (if
        // enabled) alters samples at each track's edges — see docs/IMPROVEMENT_PLAN.md P3.
        Text("FLAC · lossless · \(session.bitDepth)-bit")
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private var audioPolishRow: some View {
        HStack(spacing: 16) {
            HStack {
                Text("Fade at boundaries:")
                    .foregroundStyle(.secondary)
                Slider(value: $session.fadeDurationMilliseconds, in: 0...100, step: 1)
                    .frame(width: 140)
                Text("\(Int(session.fadeDurationMilliseconds)) ms")
                    .font(.system(.body, design: .monospaced))
                    .frame(width: 72, alignment: .leading)
            }

            Toggle("Reduce clicks/pops", isOn: $session.declickEnabled)
        }
        .font(.callout)
    }

    private var trackTable: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(metadata.tracks) { track in
                HStack {
                    Text(metadata.resolvedFilename(for: track, template: session.fileNameTemplate))
                        .font(.system(.callout, design: .monospaced))
                    Spacer()
                    statusView(for: session.status(for: track))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private func statusView(for status: TrackExportStatus) -> some View {
        switch status {
        case .queued:
            Text("Queued").foregroundStyle(.secondary)
        case .exporting:
            ProgressView().controlSize(.small)
        case .done:
            Label("Done", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .skipped:
            Label("Skipped", systemImage: "arrow.uturn.forward.circle").foregroundStyle(.secondary)
        case .failed(let message):
            Label(message, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
        }
    }

    private var footer: some View {
        HStack {
            Text("\(session.completedCount) of \(metadata.tracks.count) tracks processed")
                .foregroundStyle(.secondary)
            Spacer()
            Button {
                Task { await session.exportAll() }
            } label: {
                Label("Export All", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.borderedProminent)
            .disabled(session.isExporting || metadata.tracks.isEmpty)
        }
    }
}
