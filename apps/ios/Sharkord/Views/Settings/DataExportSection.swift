import SwiftUI
import UniformTypeIdentifiers

// Download Your Data on the web: the json from /export, saved where the person picks
struct DataExportSection: View {
    private enum Phase {
        case idle
        case downloading
        case saving(ExportDocument)
        case failed(String)
    }

    @Environment(SessionStore.self) private var session

    @State private var phase = Phase.idle

    private var isDownloading: Bool {
        if case .downloading = phase {
            return true
        }

        return false
    }

    private var document: ExportDocument? {
        if case let .saving(document) = phase {
            return document
        }

        return nil
    }

    private var failure: String? {
        if case let .failed(message) = phase {
            return message
        }

        return nil
    }

    private var isSaving: Binding<Bool> {
        Binding(
            get: { document != nil },
            set: { isPresented in
                if !isPresented {
                    phase = .idle
                }
            }
        )
    }

    private var footer: Text {
        if let failure {
            return Text(verbatim: failure)
        }

        return Text("A copy of your account, every message you wrote on this server and links to the files you uploaded, as one JSON file.")
    }

    var body: some View {
        Section {
            Button(action: download) {
                HStack {
                    Text("Download Your Data")

                    Spacer()

                    if isDownloading {
                        ProgressView()
                    }
                }
            }
            .disabled(isDownloading)
        } header: {
            Text("Your Data")
        } footer: {
            footer
                .wrappingFooter()
        }
        .fileExporter(
            isPresented: isSaving,
            document: document,
            contentType: .json,
            defaultFilename: "sharkord-export"
        ) { _ in
            phase = .idle
        }
    }

    private func download() {
        guard let address = session.address, let token = session.token else {
            return
        }

        phase = .downloading

        Task {
            do {
                let data = try await DataExportAPI.download(from: address, token: token)

                phase = .saving(ExportDocument(data: data))
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
    }
}

private struct ExportDocument: FileDocument {
    static let readableContentTypes = [UTType.json]

    let data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
