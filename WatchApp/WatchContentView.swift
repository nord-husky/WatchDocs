import SwiftUI

struct WatchContentView: View {
    @StateObject private var receiver = WatchDocumentReceiver.shared
    @State private var navigationPath: [DocumentManifest] = []

    var body: some View {
        NavigationStack(path: $navigationPath) {
            Group {
                if receiver.isLoading && receiver.documents.isEmpty {
                    ProgressView("Loading...")
                } else if receiver.documents.isEmpty {
                    Text("No documents yet. Add files from the iPhone app.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                } else {
                    List {
                        ForEach(receiver.documents) { manifest in
                            HStack(spacing: 4) {
                                NavigationLink(value: manifest) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(manifest.title)
                                            .lineLimit(2)
                                        Text("\(manifest.sourceType.rawValue.uppercased()) • \(manifest.pageCount) pages")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }

                                Button(role: .destructive) {
                                    delete(manifest)
                                } label: {
                                    Image(systemName: "trash")
                                        .frame(width: 30, height: 30)
                                        .accessibilityLabel("Delete")
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Documents")
            .navigationDestination(for: DocumentManifest.self) { manifest in
                WatchDocumentViewer(manifest: manifest, receiver: receiver)
            }
            .onChange(of: receiver.documents) { _, documents in
                navigationPath.removeAll { selected in
                    !documents.contains { $0.id == selected.id }
                }
            }
            .alert("Document Error", isPresented: errorBinding) {
                Button("OK") {
                    receiver.lastErrorMessage = nil
                }
            } message: {
                Text(receiver.lastErrorMessage ?? "")
            }
        }
        .task {
            receiver.start()
        }
    }

    private func delete(_ manifest: DocumentManifest) {
        navigationPath.removeAll { $0.id == manifest.id }
        receiver.delete(manifest)
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { receiver.lastErrorMessage != nil },
            set: { if !$0 { receiver.lastErrorMessage = nil } }
        )
    }
}
