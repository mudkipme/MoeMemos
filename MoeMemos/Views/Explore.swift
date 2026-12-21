//
//  Explore.swift
//  MoeMemos
//
//  Created by Mudkip on 2023/3/26.
//

import SwiftUI
import DesignSystem
import Account

struct Explore: View {
    @State private var actionError: Error?
    @State private var viewModel = ExploreViewModel()
    @State private var searchString = ""
    @State private var isSearchPresented = false
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(AccountViewModel.self) private var accountViewModel: AccountViewModel

    private var normalizedSearchQuery: String {
        ExploreViewModel.normalizeQuery(searchString) ?? ""
    }

    var body: some View {
        let isAdmin = accountViewModel.currentUser?.isAdmin ?? false
        let isSearchPending = viewModel.inited && normalizedSearchQuery != (viewModel.currentQuery ?? "")

        Group {
            if (viewModel.loading || !viewModel.inited || isSearchPending) && viewModel.memoList.isEmpty {
                ProgressView("common.loading")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let loadError = viewModel.loadError, viewModel.memoList.isEmpty {
                ContentUnavailableView {
                    Label("common.load-failed", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(loadError)
                } actions: {
                    Button("common.retry") {
                        Task { await viewModel.loadMemos(query: normalizedSearchQuery) }
                    }
                }
            } else if viewModel.memoList.isEmpty {
                if !normalizedSearchQuery.isEmpty {
                    ContentUnavailableView {
                        Label("search.no-results", systemImage: "magnifyingglass")
                    } description: {
                        Text(normalizedSearchQuery)
                    } actions: {
                        Button("search.clear") { searchString = "" }
                    }
                } else {
                    ContentUnavailableView("explore.empty", systemImage: "globe")
                }
            } else {
                List(viewModel.memoList, id: \.remoteId) { memo in
                    Section {
                        ExploreMemoCard(memo: memo, isAdmin: isAdmin) { remoteId, content, visibility in
                            try await viewModel.editMemo(remoteId: remoteId, content: content, visibility: visibility)
                        }
                        .onAppear {
                            guard let nextToLast = viewModel.memoList.dropLast().last, nextToLast.remoteId == memo.remoteId else { return }
                            Task {
                                do {
                                    try await viewModel.loadMoreMemos()
                                } catch {
                                    actionError = error
                                }
                            }
                        }
                    }
                }
                .listStyle(InsetGroupedListStyle())
            }
        }
        .errorToast($actionError)
        .navigationTitle("explore")
        .toolbar {
            if #available(iOS 26.0, *) {
                DefaultToolbarItem(kind: .search, placement: horizontalSizeClass == .regular ? .topBarTrailing : .bottomBar)
                    .prioritizeVisibility()
            }
        }
        .searchable(text: $searchString, isPresented: $isSearchPresented)
        .registerSearchShortcut(isPresented: $isSearchPresented)
        .compactSearchToolbar()
        .onSubmit(of: .search) {
            Task {
                await viewModel.loadMemos(query: normalizedSearchQuery)
            }
        }
        .task(id: normalizedSearchQuery) {
            let query = normalizedSearchQuery
            if !query.isEmpty {
                try? await Task.sleep(for: .milliseconds(300))
            }
            guard !Task.isCancelled else { return }
            guard (!viewModel.inited && !viewModel.loading) || (viewModel.currentQuery ?? "") != query else { return }
            await viewModel.loadMemos(query: query)
        }
        .refreshable {
            await viewModel.loadMemos(query: normalizedSearchQuery)
        }
    }
}
