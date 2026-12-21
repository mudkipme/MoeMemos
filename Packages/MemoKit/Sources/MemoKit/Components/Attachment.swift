import SwiftUI
import Models
import MemoData
import DesignSystem

public struct Attachment: View {
    public let resource: any ResourcePresentable
    private let resourceManager: (any ResourceManager)?
    @Environment(AccountManager.self) private var memosManager: AccountManager
    @Environment(\.openURL) private var openURL
    @State private var downloadedURL: URL?
    @State private var actionError: Error?
    @State private var downloading = false

    public init(resource: any ResourcePresentable, resourceManager: (any ResourceManager)? = nil) {
        self.resource = resource
        self.resourceManager = resourceManager
    }

    public var body: some View {
        let button = Button {
            Task {
                do {
                    if let stored = resource as? StoredResource {
                        downloading = true
                        if let localPath = stored.localPath, FileManager.default.fileExists(atPath: localPath) {
                            downloadedURL = URL(fileURLWithPath: localPath)
                        } else if let memos = memosManager.currentService {
                            downloadedURL = try await memos.ensureLocalResourceFile(id: stored.id)
                        }
                    } else if let url = resource.url {
                        if url.isFileURL {
                            downloadedURL = url
                        } else if let remote = memosManager.currentRemoteService {
                            downloading = true
                            downloadedURL = try await remote.download(url: url, mimeType: resource.mimeType)
                        } else {
                            openURL(url)
                        }
                    } else {
                        throw MoeMemosError.invalidParams
                    }
                } catch {
                    actionError = error
                }
                downloading = false
            }
        } label: {
            HStack {
                Image(systemName: "paperclip")
                Text(resource.filename)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .buttonStyle(BorderlessButtonStyle())
        .padding([.top, .bottom], 5)
        .errorToast($actionError)
        .toast(isPresenting: $downloading, alertType: .loading)
        .fullScreenCover(item: $downloadedURL) { url in
            QuickLookPreview(selectedURL: url, urls: [url])
                .edgesIgnoringSafeArea(.bottom)
                .background(TransparentBackground())
        }

        if resourceManager != nil, resource is StoredResource {
            button.contextMenu {
                menu()
            }
        } else {
            button
        }
    }

    @ViewBuilder
    func menu() -> some View {
        if let resourceManager, let storedResource = resource as? StoredResource {
            Button(role: .destructive, action: {
                Task {
                    do {
                        try await resourceManager.deleteResource(id: storedResource.id)
                    } catch {
                        actionError = error
                    }
                }
            }, label: {
                Label(resourceManager.removalLabel, systemImage: "trash")
            })
        }
    }
}
