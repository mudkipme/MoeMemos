//
//  Settings.swift
//  MoeMemos
//
//  Created by Mudkip on 2022/9/5.
//

import MemoData
import SwiftUI
import UIKit
import Models
import Account
import Env

struct Settings: View {
    @Environment(AppInfo.self) var appInfo: AppInfo
    @Environment(AccountViewModel.self) var accountViewModel
    @Environment(AppLockManager.self) private var appLockManager
    @State private var supportPurchaseStore = SupportPurchaseStore()
    @State private var currentIcon = AlternateAppIcon(alternateIconName: UIApplication.shared.alternateIconName)
    @State private var appLockErrorMessage: String?

    var body: some View {
        @Bindable var accountViewModel = accountViewModel
        @Bindable var appLockManager = appLockManager
        List {
            AccountSectionView()

            Section {
                Toggle(isOn: appLockBinding) {
                    Label(appLockManager.biometry.settingsToggleTitleKey, systemImage: appLockManager.biometry.systemImage)
                }
                .disabled(appLockManager.isAuthenticating)

                if appLockManager.isEnabled {
                    Picker(selection: $appLockManager.timeout) {
                        ForEach(AppLockTimeout.allCases) { timeout in
                            Text(timeout.localizedTitleKey).tag(timeout)
                        }
                    } label: {
                        Label("settings.app-lock.timeout", systemImage: "timer")
                    }
                }
            } header: {
                Text("settings.security")
            }

            Section {
                if supportPurchaseStore.hasPurchased {
                    Label("settings.support.thanks", systemImage: "heart.fill")
                        .foregroundStyle(.tint)
                } else {
                    Button {
                        Task {
                            await supportPurchaseStore.purchase()
                        }
                    } label: {
                        HStack {
                            Label("settings.support.buy", systemImage: "cup.and.saucer.fill")
                            Spacer()
                            if supportPurchaseStore.isLoading {
                                ProgressView()
                            } else if let product = supportPurchaseStore.product {
                                Text(product.displayPrice)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .disabled(supportPurchaseStore.product == nil || supportPurchaseStore.isPurchasing)

                    if supportPurchaseStore.isPurchasing {
                        HStack {
                            Spacer()
                            ProgressView()
                            Spacer()
                        }
                    }
                }

                if UIApplication.shared.supportsAlternateIcons {
                    NavigationLink {
                        AppIconSettingsView(supportPurchaseStore: supportPurchaseStore)
                    } label: {
                        HStack {
                            Label("settings.app-icon", systemImage: "app.badge")
                            Spacer()
                            Image(currentIcon.previewImageName)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 24, height: 24)
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(.primary.opacity(0.12), lineWidth: 0.5)
                                }
                        }
                    }
                }
            } header: {
                HStack {
                    Text("settings.support")
                    Spacer()

                    if !supportPurchaseStore.hasPurchased {
                        if supportPurchaseStore.isRestoring {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Button("settings.support.restore") {
                                Task {
                                    await supportPurchaseStore.restore()
                                }
                            }
                            .font(.caption)
                            .buttonStyle(.borderless)
                            .controlSize(.small)
                            .disabled(supportPurchaseStore.isRestoring)
                        }
                    }
                }
            }
            
            Section {
                Link(destination: appInfo.website) {
                    Label("settings.website", systemImage: "globe")
                }
                Link(destination: appInfo.privacy) {
                    Label("settings.privacy", systemImage: "lock")
                }
                Link(destination: URL(string: "https://memos.moe/ios-acknowledgements")!) {
                    Label("settings.acknowledgements", systemImage: "info.bubble")
                }
                Link(destination: URL(string: "https://github.com/mudkipme/MoeMemos/issues")!) {
                    Label("settings.report", systemImage: "smallcircle.filled.circle")
                }
                Link(destination: URL(string: "https://carmel.works")!) {
                    Label {
                        Text(verbatim: "Carmel Works")
                    } icon: {
                        Image(systemName: "sparkles")
                    }
                }
            } header: {
                Text("settings.about")
            } footer: {
                Text(appInfo.registration)
            }
        }
        .onAppear {
            currentIcon = AlternateAppIcon(alternateIconName: UIApplication.shared.alternateIconName)
            supportPurchaseStore.prepareIfNeeded()
            appLockManager.refreshBiometry()
        }
        .alert(
            "settings.support.error.title",
            isPresented: Binding(
                get: { supportPurchaseStore.errorMessage != nil },
                set: { shouldShow in
                    if !shouldShow {
                        supportPurchaseStore.errorMessage = nil
                    }
                }
            )
        ) {
            Button("common.ok", role: .cancel) {}
        } message: {
            Text(supportPurchaseStore.errorMessage ?? "")
        }
        .alert(
            "settings.app-lock.error.title",
            isPresented: Binding(
                get: { appLockErrorMessage != nil },
                set: { shouldShow in
                    if !shouldShow {
                        appLockErrorMessage = nil
                    }
                }
            )
        ) {
            Button("common.ok", role: .cancel) {}
        } message: {
            Text(appLockErrorMessage ?? "")
        }
        .navigationTitle("settings")
    }

    private var appLockBinding: Binding<Bool> {
        Binding(
            get: { appLockManager.isEnabled },
            set: { newValue in
                Task {
                    let reasonKey = newValue ? "settings.app-lock.reason.enable" : "settings.app-lock.reason.disable"
                    let result = await appLockManager.setEnabled(
                        newValue,
                        reason: NSLocalizedString(reasonKey, comment: "")
                    )
                    switch result {
                    case .success, .cancelled:
                        break
                    case .unavailable:
                        appLockErrorMessage = NSLocalizedString("settings.app-lock.error.unavailable", comment: "")
                    case .failed(let message):
                        appLockErrorMessage = message
                    }
                }
            }
        )
    }
}
