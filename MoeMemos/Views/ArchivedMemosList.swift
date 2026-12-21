//
//  ArchivedMemosList.swift
//  MoeMemos
//
//  Created by Mudkip on 2022/9/6.
//

import MemoData
import SwiftUI
import Models
import DesignSystem

struct ArchivedMemosList: View {
    @State private var viewModel = ArchivedMemoListViewModel()
    @State private var searchString = ""
    @State private var isSearchPresented = false
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var loading = true
    @State private var loadError: String?
    @Environment(MemosViewModel.self) private var memosViewModel: MemosViewModel
    @State private var manualSyncAlertMessage: String?
    @State private var showingManualSyncAlert = false
    @State private var showingHigherV1SyncConfirmation = false

    var body: some View {
        let filteredMemoList = filterMemoList(viewModel.archivedMemoList)
        let unsyncedCount = memosViewModel.unsyncedCount
        let canSync = ((try? memosViewModel.service) as? SyncableService) != nil

        Group {
            if loading && viewModel.archivedMemoList.isEmpty {
                ProgressView("common.loading")
            } else if let loadError, viewModel.archivedMemoList.isEmpty {
                ContentUnavailableView {
                    Label("common.load-failed", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(loadError)
                } actions: {
                    Button("common.retry") { Task { await loadMemos() } }
                }
            } else if filteredMemoList.isEmpty {
                if !searchString.isEmpty {
                    ContentUnavailableView {
                        Label("search.no-results", systemImage: "magnifyingglass")
                    } description: {
                        Text(searchString)
                    } actions: {
                        Button("search.clear") { searchString = "" }
                    }
                } else {
                    ContentUnavailableView("memo.archived.empty", systemImage: "archivebox")
                }
            } else {
                List(filteredMemoList, id: \.id) { memo in
                    Section {
                        ArchivedMemoCard(memo, archivedViewModel: viewModel)
                    }
                }
                .listStyle(InsetGroupedListStyle())
            }
        }
        .navigationTitle("memo.archived")
        .toolbar {
            if canSync {
                ToolbarItem(placement: .topBarTrailing) {
                    SyncStatusBadge(
                        syncing: memosViewModel.syncing,
                        unsyncedCount: unsyncedCount,
                        hasAuthError: memosViewModel.syncAuthError
                    ) {
                        triggerManualSync()
                    }
                }
            }
            if #available(iOS 26.0, *) {
                DefaultToolbarItem(kind: .search, placement: horizontalSizeClass == .regular ? .topBarTrailing : .bottomBar)
                    .prioritizeVisibility()
            }
        }
        .task {
            await loadMemos()
        }
        .searchable(text: $searchString, isPresented: $isSearchPresented)
        .registerSearchShortcut(isPresented: $isSearchPresented)
        .compactSearchToolbar()
        .alert(NSLocalizedString("sync.failed.title", comment: "Manual sync failed alert title"), isPresented: $showingManualSyncAlert) {
            Button(NSLocalizedString("common.ok", comment: "OK button label"), role: .cancel) {}
        } message: {
            Text(manualSyncAlertMessage ?? NSLocalizedString("Unknown error.", comment: ""))
        }
        .confirmationDialog(NSLocalizedString("compat.continue-sync.title", comment: "Higher version sync confirmation title"), isPresented: $showingHigherV1SyncConfirmation, titleVisibility: .visible) {
            Button(NSLocalizedString("common.cancel", comment: "Cancel button label"), role: .cancel) {}
            Button(NSLocalizedString("compat.action.still-sync", comment: "Force sync button label")) {
                triggerManualSync(forceHigherV1VersionSync: true)
            }
        } message: {
            Text(manualSyncAlertMessage ?? moeMemosHigherMemosVersionSyncWarning)
        }
    }

    private func loadMemos() async {
        loading = true
        loadError = nil
        defer { loading = false }
        do {
            try await viewModel.loadArchivedMemos()
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func triggerManualSync(forceHigherV1VersionSync: Bool = false) {
        Task {
            do {
                try await memosViewModel.syncNow(trigger: .manual, forceHigherV1VersionSync: forceHigherV1VersionSync)
                try await viewModel.reloadArchivedMemos()
            } catch let error as ManualSyncCompatibilityError {
                switch error {
                case .unsupportedVersion:
                    manualSyncAlertMessage = error.localizedDescription
                    showingManualSyncAlert = true
                case .higherV1VersionNeedsConfirmation(version: _):
                    manualSyncAlertMessage = error.localizedDescription
                    showingHigherV1SyncConfirmation = true
                }
            } catch {
                try? await viewModel.reloadArchivedMemos()
                manualSyncAlertMessage = error.localizedDescription
                showingManualSyncAlert = true
            }
        }
    }
    
    private func filterMemoList(_ memoList: [StoredMemo]) -> [StoredMemo] {
        var memoList = memoList
        if !searchString.isEmpty {
            memoList = memoList.filter({ memo in
                memo.content.localizedCaseInsensitiveContains(searchString)
            })
        }
        
        return memoList
    }
}
