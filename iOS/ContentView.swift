import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @ObservedObject var library: IPhoneDocumentLibrary
    @ObservedObject private var watchTransferService = WatchTransferService.shared
    @State private var isImporterPresented = false
    @State private var showWatchInstallHelp = false

    private var supportedTypes: [UTType] {
        [.pdf, UTType(filenameExtension: "docx") ?? UTType("org.openxmlformats.wordprocessingml.document")!]
    }

    var body: some View {
        NavigationStack {
            List {
                WatchInstallSection(
                    installationState: watchTransferService.installationState,
                    isRefreshing: watchTransferService.isCheckingInstallationState,
                    onRefresh: { watchTransferService.refreshInstallationState() },
                    onInstallHelp: { showWatchInstallHelp = true }
                )

                if library.records.isEmpty {
                    ContentUnavailableView(
                        "No documents",
                        systemImage: "doc.text",
                        description: Text("Add PDF or DOCX files to prepare them for Apple Watch.")
                    )
                } else {
                    ForEach(library.records) { record in
                        DocumentRow(
                            record: record,
                            onSend: { library.sendToWatch(record) },
                            onDelete: { library.delete(record) }
                        )
                    }
                }
            }
            .navigationTitle("Documents")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        isImporterPresented = true
                    } label: {
                        Label("Add PDF/DOCX", systemImage: "plus")
                    }
                    .disabled(library.isImporting)
                }
            }
            .overlay {
                if library.isImporting {
                    ProgressView("Preparing documents...")
                        .padding()
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                }
            }
            .fileImporter(
                isPresented: $isImporterPresented,
                allowedContentTypes: supportedTypes,
                allowsMultipleSelection: true
            ) { result in
                switch result {
                case .success(let urls):
                    library.importFiles(urls)
                case .failure(let error):
                    library.lastErrorMessage = error.localizedDescription
                }
            }
            .alert("Document Error", isPresented: errorBinding) {
                Button("OK") {
                    library.lastErrorMessage = nil
                }
            } message: {
                Text(library.lastErrorMessage ?? "")
            }
            .alert("Install WatchDocs on Apple Watch", isPresented: $showWatchInstallHelp) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(WatchTransferService.installInstructions)
            }
            .onAppear {
                watchTransferService.refreshInstallationState()
            }
        }
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { library.lastErrorMessage != nil },
            set: { if !$0 { library.lastErrorMessage = nil } }
        )
    }
}

private struct WatchInstallSection: View {
    let installationState: WatchInstallationState
    let isRefreshing: Bool
    let onRefresh: () -> Void
    let onInstallHelp: () -> Void

    var body: some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: installationState.canTransfer ? "applewatch.radiowaves.left.and.right" : "applewatch")
                    .foregroundStyle(installationState.canTransfer ? .green : .orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Apple Watch")
                        .font(.headline)
                    Text(installationState.title)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            if !installationState.canTransfer {
                Button {
                    onInstallHelp()
                } label: {
                    Label("Install on Apple Watch", systemImage: "square.and.arrow.down")
                }
            }

            if !installationState.canTransfer {
                Button {
                    onRefresh()
                } label: {
                    if isRefreshing {
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Checking Watch Status")
                        }
                    } else {
                        Label("Refresh Watch Status", systemImage: "arrow.clockwise")
                    }
                }
                .disabled(isRefreshing)
            }
        } footer: {
            if !installationState.canTransfer {
                Text("iOS does not allow apps to install companion watchOS apps automatically. Use the Apple Watch app on this iPhone to install WatchDocs.")
            }
        }
    }
}

private struct DocumentRow: View {
    let record: LocalDocumentRecord
    let onSend: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(record.title)
                        .font(.headline)
                    Text(metadataText)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(record.status.rawValue)
                    .font(.caption)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(statusColor.opacity(0.14), in: Capsule())
                    .foregroundStyle(statusColor)
            }

            if let errorMessage = record.errorMessage, record.status == .failed {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                if canSendToWatch {
                    Button {
                        onSend()
                    } label: {
                        Label("Send to Watch", systemImage: "applewatch")
                    }
                }

                Spacer()

                Button(role: .destructive) {
                    onDelete()
                } label: {
                    Image(systemName: "trash")
                        .accessibilityLabel("Delete")
                }
            }
            .buttonStyle(.borderless)
            .font(.subheadline)
        }
        .padding(.vertical, 6)
    }

    private var metadataText: String {
        let type = record.sourceType?.rawValue.uppercased() ?? record.originalFileName
        let packageSize = record.packageSizeBytes.map { " • Watch package \(ByteCountFormatter.string(fromByteCount: $0, countStyle: .file))" } ?? ""
        if let pageCount = record.pageCount {
            return "\(type) • \(pageCount) page\(pageCount == 1 ? "" : "s")\(packageSize)"
        }
        return type
    }

    private var statusColor: Color {
        switch record.status {
        case .notPrepared:
            return .secondary
        case .ready:
            return .blue
        case .queued:
            return .orange
        case .sent:
            return .green
        case .failed:
            return .red
        }
    }

    private var canSendToWatch: Bool {
        record.status == .ready
    }
}
