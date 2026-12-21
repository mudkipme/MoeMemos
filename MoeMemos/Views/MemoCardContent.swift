//
//  MemoCardContent.swift
//  MoeMemos
//
//  Created by Mudkip on 2023/3/26.
//

import SwiftUI
import MarkdownView
import Markdown
import Models
import MemoData
import MemoKit

@MainActor
struct MemoCardContent: View {
    private enum MemoResource: Identifiable {
        case images([any ResourcePresentable])
        case attachment(any ResourcePresentable)
        
        var id: String {
            switch self {
            case .images(let resources):
                return resources.map { resource in
                    if let stored = resource as? StoredResource {
                        return "\(stored.id)"
                    }
                    if let url = resource.url {
                        return url.absoluteString
                    }
                    return "\(resource.filename)|\(resource.createdAt.timeIntervalSince1970)"
                }.joined(separator: ",")
            case .attachment(let resource):
                if let stored = resource as? StoredResource {
                    return "\(stored.id)"
                }
                if let url = resource.url {
                    return url.absoluteString
                }
                return "\(resource.filename)|\(resource.createdAt.timeIntervalSince1970)"
            }
        }
    }

    let memo: any MemoPresentable
    let toggleTaskItem: ((String) -> Void)?
    let truncate: Bool
    let textSelectionEnabled: Bool
    
    @Environment(\.colorScheme) var colorScheme
    @Environment(AccountManager.self) private var accountManager
    @State private var cachedRawMarkdown: String
    @State private var cachedPreprocessedMarkdown: String
    @State private var truncated: Bool

    init(
        memo: any MemoPresentable,
        toggleTaskItem: ((String) -> Void)? = nil,
        truncate: Bool = false,
        textSelectionEnabled: Bool = false
    ) {
        self.memo = memo
        self.toggleTaskItem = toggleTaskItem
        self.truncate = truncate
        self.textSelectionEnabled = textSelectionEnabled
        let content = memo.content
        _cachedRawMarkdown = State(initialValue: content)
        let preprocessResult = MemoMarkdownPreprocessor.preprocess(content, truncate: truncate)
        _cachedPreprocessedMarkdown = State(initialValue: MemoTagMarkdownPreprocessor.preprocessForDisplay(preprocessResult.0))
        _truncated = State(initialValue: preprocessResult.1)
    }
    
    var body: some View {
        VStack(alignment: .leading) {
            markdownContent
            
            if truncated {
                Text("memo.view-more")
                    .foregroundStyle(.tint)
            }
            
            ForEach(resources()) { content in
                resourceView(for: content)
            }
            if let location = memo.location, location.isValid {
                MemoLocationView(location: location)
            }
        }
        .onChange(of: memo.content) { _, newContent in
            guard newContent != cachedRawMarkdown else {
                return
            }
            cachedRawMarkdown = newContent
            let preprocessResult = MemoMarkdownPreprocessor.preprocess(newContent, truncate: self.truncate)
            cachedPreprocessedMarkdown = MemoTagMarkdownPreprocessor.preprocessForDisplay(preprocessResult.0)
            truncated = preprocessResult.1
        }
    }

    @ViewBuilder
    private var markdownContent: some View {
        let hostURL = accountManager.currentAccount?.hostURL
        let remoteService = accountManager.currentRemoteService

        if textSelectionEnabled {
            MarkdownText(cachedPreprocessedMarkdown)
                .markdownTaskListMarker { listItem in
                    taskListMarker(for: listItem)
                }
                .authenticatedMarkdownImages(remoteService: remoteService, hostURL: hostURL)
        } else {
            MarkdownView(cachedPreprocessedMarkdown)
                .markdownTaskListMarker { listItem in
                    taskListMarker(for: listItem)
                }
                .authenticatedMarkdownImages(remoteService: remoteService, hostURL: hostURL)
        }
    }

    private func taskListMarker(for listItem: ListItem) -> some View {
        Button {
            toggleTaskItem?(toggledMarkdown(for: listItem))
        } label: {
            Image(systemName: listItem.checkbox == .checked ? "checkmark.square.fill" : "square")
                .symbolRenderingMode(.hierarchical)
                .imageScale(.medium)
        }
        .buttonStyle(.borderless)
        .disabled(truncated || toggleTaskItem == nil)
        .accessibilityLabel(Text("memo.checklist-item"))
        .accessibilityValue(Text(LocalizedStringKey(listItem.checkbox == .checked ? "memo.checked" : "memo.unchecked")))

    }
    
    @ViewBuilder
    private func resourceView(for content: MemoResource) -> some View {
        switch content {
        case .images(let urls):
            MemoCardImageView(media: urls)
        case .attachment(let resource):
            Attachment(resource: resource)
        }
    }

    private func resources() -> [MemoResource] {
        var attachments = [MemoResource]()
        let resourceList = memo.attachments
        let imageResources = resourceList.filter { resource in
            resource.mimeType.hasPrefix("image/") == true || resource.mimeType.hasPrefix("video/") == true
        }
        let otherResources = resourceList.filter { resource in
            !(resource.mimeType.hasPrefix("image/") == true) && !(resource.mimeType.hasPrefix("video/") == true)
        }
        
        if !imageResources.isEmpty {
            attachments.append(.images(imageResources))
        }
        
        attachments += otherResources.map { .attachment($0) }
        return attachments
    }

    private func toggledMarkdown(for listItem: ListItem) -> String {
        var node = listItem
        node.checkbox = listItem.checkbox == .checked ? .unchecked : .checked
        return MemoTagMarkdownPreprocessor.restoreRawMarkdown(node.root.format())
    }
}

private extension View {
    @ViewBuilder
    func authenticatedMarkdownImages(remoteService: (any RemoteService)?, hostURL: URL?) -> some View {
        if let remoteService {
            let renderer = AuthenticatedMarkdownImageRenderer(remoteService: remoteService, hostURL: hostURL)
            self
                .markdownElementRenderer(.image(renderer, urlScheme: "https"))
                .markdownElementRenderer(.image(renderer, urlScheme: "http"))
                .markdownElementRenderer(.image(renderer, urlScheme: MemoTagMarkdownPreprocessor.relativeImageScheme))
        } else {
            self
        }
    }
}

private struct AuthenticatedMarkdownImageRenderer: MarkdownImageRenderer {
    let remoteService: any RemoteService
    let hostURL: URL?

    func makeBody(configuration: Configuration) -> some View {
        AuthenticatedMarkdownImageView(
            configuration: configuration,
            remoteService: remoteService,
            hostURL: hostURL
        )
    }
}

@MainActor
private struct AuthenticatedMarkdownImageView: View {
    let configuration: MarkdownImageRendererConfiguration
    let remoteService: any RemoteService
    let hostURL: URL?

    @State private var uiImage: UIImage?
    @State private var failed = false
    @State private var reloadToken = 0

    private var resolvedURL: URL? {
        if let relativeSource = MemoTagMarkdownPreprocessor.relativeImageSource(from: configuration.url) {
            guard let hostURL else { return nil }
            let base: URL
            if relativeSource.hasPrefix("/") || relativeSource.hasPrefix("//") || hostURL.absoluteString.hasSuffix("/") {
                base = hostURL
            } else {
                base = hostURL.appendingPathComponent("")
            }
            return URL(string: relativeSource, relativeTo: base)?.absoluteURL
        }
        return configuration.url
    }

    var body: some View {
        if let url = resolvedURL {
            VStack(alignment: .leading) {
                if let uiImage {
                    Image(uiImage: uiImage)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: uiImage.size.width)
                } else if failed {
                    Image(systemName: "photo")
                        .foregroundStyle(.secondary)
                        .padding(8)
                        .onTapGesture {
                            failed = false
                            reloadToken += 1
                        }
                } else {
                    ProgressView()
                        .frame(maxWidth: 50, alignment: .leading)
                }

                if uiImage != nil, let alt = configuration.alternativeText, !alt.isEmpty {
                    SwiftUI.Text(alt)
                        .foregroundStyle(.secondary)
                        .font(.callout)
                }
            }
            .task(id: "\(url.absoluteString)#\(reloadToken)") {
                await loadImage(from: url)
            }
        } else if let alt = configuration.alternativeText, !alt.isEmpty {
            SwiftUI.Text(alt)
        }
    }

    private func loadImage(from url: URL) async {
        failed = false
        do {
            let localURL = try await remoteService.download(url: url, mimeType: nil)
            guard !Task.isCancelled else { return }
            if let loaded = await Self.decodeImage(at: localURL) {
                guard !Task.isCancelled else { return }
                uiImage = loaded
            } else {
                failed = true
            }
        } catch {
            if !Self.isCancellation(error) {
                failed = true
            }
        }
    }

    private nonisolated static func decodeImage(at url: URL) async -> UIImage? {
        await Task.detached(priority: .userInitiated) {
            UIImage(contentsOfFile: url.path)
        }.value
    }

    private static func isCancellation(_ error: Error) -> Bool {
        if Task.isCancelled || error is CancellationError {
            return true
        }
        if let urlError = error as? URLError, urlError.code == .cancelled {
            return true
        }
        return false
    }
}
