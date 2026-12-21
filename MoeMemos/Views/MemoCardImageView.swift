//
//  MemoCardImageView.swift
//  MoeMemos
//
//  Created by Mudkip on 2022/12/26.
//

import MemoData
import SwiftUI
import Models
import MemoKit
import DesignSystem

struct MemoCardImageView: View {
    let media: [any ResourcePresentable]

    @State private var imagePreviewURL: URL?
    @Environment(AccountManager.self) private var memosManager: AccountManager
    @Environment(\.openURL) private var openURL
    @State private var resolvedURLs = [String: URL]()
    @State private var failedKeys = Set<String>()

    private func key(for resource: any ResourcePresentable, index: Int) -> String {
        if let stored = resource as? StoredResource {
            return "\(stored.id)"
        }
        if let url = resource.url {
            return url.absoluteString
        }
        return "\(resource.filename)|\(resource.createdAt.timeIntervalSince1970)|\(index)"
    }

    private func storedResource(from resource: any ResourcePresentable) -> StoredResource? {
        resource as? StoredResource
    }

    private func localURL(for resource: any ResourcePresentable, key: String) -> URL? {
        if let resolved = resolvedURLs[key] {
            return resolved
        }
        if let stored = storedResource(from: resource),
           let localPath = stored.localPath,
           FileManager.default.fileExists(atPath: localPath) {
            return URL(fileURLWithPath: localPath)
        }
        if storedResource(from: resource) == nil,
           let url = resource.url,
           url.isFileURL,
           FileManager.default.fileExists(atPath: url.path) {
            return url
        }
        return nil
    }

    private func displayURL(for resource: any ResourcePresentable, key: String) -> URL? {
        if let local = localURL(for: resource, key: key) {
            return local
        }
        if storedResource(from: resource) != nil {
            // Stored resources should render from canonical local files only.
            return nil
        }
        if memosManager.currentRemoteService != nil {
            return nil
        }
        return resource.url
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

    private func resolveLocalFileIfNeeded(for resource: any ResourcePresentable, key: String) async {
        guard resolvedURLs[key] == nil else { return }
        if let stored = storedResource(from: resource) {
            guard let memos = memosManager.currentService else { return }
            if let localPath = stored.localPath, FileManager.default.fileExists(atPath: localPath) {
                resolvedURLs[key] = URL(fileURLWithPath: localPath)
                return
            }
            do {
                resolvedURLs[key] = try await memos.ensureLocalResourceFile(id: stored.id)
            } catch {
                return
            }
            return
        }

        guard let remoteURL = resource.url else { return }
        if remoteURL.isFileURL {
            if FileManager.default.fileExists(atPath: remoteURL.path) {
                resolvedURLs[key] = remoteURL
            }
            return
        }
        guard let remoteService = memosManager.currentRemoteService else { return }
        failedKeys.remove(key)
        do {
            let downloaded = try await remoteService.download(url: remoteURL, mimeType: resource.mimeType)
            guard !Task.isCancelled else { return }
            resolvedURLs[key] = downloaded
        } catch {
            if !Self.isCancellation(error) {
                failedKeys.insert(key)
            }
        }
    }

    @ViewBuilder
    private func getAsyncImage(resource: any ResourcePresentable, key: String, contentMode: ContentMode) -> some View {
        if resource.mimeType.hasPrefix("video/") {
            asyncVideoThumbnailImage(resource: resource, key: key, contentMode: contentMode)
        } else if resource.mimeType.hasPrefix("image/") {
            asyncImage(resource: resource, key: key, contentMode: contentMode)
        } else {
            EmptyView()
        }
    }
    
    @ViewBuilder
    private func asyncImage(resource: any ResourcePresentable, key: String, contentMode: ContentMode) -> some View {
        let url = displayURL(for: resource, key: key)
        Group {
            if url == nil && failedKeys.contains(key) {
                Image(systemName: "photo")
                    .foregroundStyle(.secondary)
            } else {
                AsyncImage(url: url) { image in
                    image
                        .resizable()
                        .aspectRatio(contentMode: contentMode)
                        .allowsHitTesting(false)
                        .clipped()
                } placeholder: {
                    ProgressView()
                }
            }
        }
        .task(id: key) {
            await resolveLocalFileIfNeeded(for: resource, key: key)
        }
    }
    
    private func asyncVideoThumbnailImage(resource: any ResourcePresentable, key: String, contentMode: ContentMode) -> some View {
        AsyncThumbnailImage(videoURL: displayURL(for: resource, key: key), contentMode: contentMode)
            .task(id: key) {
                await resolveLocalFileIfNeeded(for: resource, key: key)
            }
    }
    
    private func handleTap(resource: any ResourcePresentable, key: String) {
        if let local = localURL(for: resource, key: key) {
            imagePreviewURL = local
            return
        }

        if let stored = storedResource(from: resource), let memos = memosManager.currentService {
            Task {
                if let local = try? await memos.ensureLocalResourceFile(id: stored.id) {
                    resolvedURLs[key] = local
                    imagePreviewURL = local
                }
            }
            return
        }

        if let remoteURL = resource.url {
            if let remoteService = memosManager.currentRemoteService {
                Task {
                    failedKeys.remove(key)
                    do {
                        let local = try await remoteService.download(url: remoteURL, mimeType: resource.mimeType)
                        resolvedURLs[key] = local
                        imagePreviewURL = local
                    } catch {
                        if !Self.isCancellation(error) {
                            failedKeys.insert(key)
                        }
                    }
                }
                return
            }
            openURL(remoteURL)
        }
    }

    @ViewBuilder
    private func imageItem(resource: any ResourcePresentable, key: String, aspectRatio: CGFloat, contentMode: ContentMode) -> some View {
        // Workaround of a SwiftUI Bug:
        // - The hit testing of image need to disabled to prevent affecting the menu button
        //   in the top right of memo card.
        // - I tried using `.contentShape(Rectangle())`, it does prevent image being tapped
        //   outside the image, but also prevent the menu button from hit.
        // - If I use `Color.clear` here, SwiftUI will optimize to pass the tap gesture to
        //   the image, and it will be untapable because hit testing is disabled on image.
        // - So I use some thing should be invisible to cheat SwiftUI not to optimize.
        //
        // Please submit a pull request if you have a better solution
        Color(white: 1, opacity: 0.00001).overlay {
            getAsyncImage(resource: resource, key: key, contentMode: contentMode)
        }
        .aspectRatio(aspectRatio, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .cornerRadius(8)
        .onTapGesture {
            handleTap(resource: resource, key: key)
        }
    }

    @ViewBuilder
    private var content: some View {
        if media.count == 1 {
            imageItem(resource: media[0], key: key(for: media[0], index: 0), aspectRatio: 16.0 / 9.0, contentMode: .fit)
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 5)], spacing: 5) {
                ForEach(Array(media.enumerated()), id: \.offset) { index, resource in
                    imageItem(resource: resource, key: key(for: resource, index: index), aspectRatio: 1.0, contentMode: .fill)
                }
            }
        }
    }

    var body: some View {
        content
            .padding([.bottom], 10)
            .fullScreenCover(item: $imagePreviewURL) { url in
                let urls = media.enumerated().compactMap { index, resource in
                    localURL(for: resource, key: key(for: resource, index: index))
                }
                QuickLookPreview(selectedURL: url, urls: urls.isEmpty ? [url] : urls)
                    .edgesIgnoringSafeArea(.bottom)
                    .background(TransparentBackground())
            }
    }
}
