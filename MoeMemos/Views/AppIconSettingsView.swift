import SwiftUI
import UIKit

struct AppIconSettingsView: View {
    let supportPurchaseStore: SupportPurchaseStore

    @State private var currentIcon = AlternateAppIcon(alternateIconName: UIApplication.shared.alternateIconName)
    @State private var isUpdatingIcon = false
    @State private var iconErrorMessage: String?

    var body: some View {
        List {
            if !supportPurchaseStore.hasPurchased {
                Section {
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
                } header: {
                    HStack {
                        Text("settings.support")
                        Spacer()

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
                ForEach(AlternateAppIcon.allCases) { icon in
                    let isLocked = icon.requiresSupport && !supportPurchaseStore.hasPurchased
                    Button {
                        handleTap(icon: icon, isLocked: isLocked)
                    } label: {
                        HStack(spacing: 14) {
                            Image(icon.previewImageName)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 52, height: 52)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(.primary.opacity(0.12), lineWidth: 0.5)
                                }

                            Text(icon.titleKey)
                                .foregroundStyle(.primary)

                            Spacer()

                            if icon == currentIcon {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(.tint)
                                    .fontWeight(.semibold)
                            } else if isLocked {
                                Image(systemName: "lock.fill")
                                    .foregroundStyle(.secondary)
                                    .font(.subheadline)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .disabled(isUpdatingIcon || (isLocked && (supportPurchaseStore.product == nil || supportPurchaseStore.isPurchasing)))
                }
            }
        }
        .navigationTitle("settings.app-icon")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            currentIcon = AlternateAppIcon(alternateIconName: UIApplication.shared.alternateIconName)
            supportPurchaseStore.prepareIfNeeded()
        }
        .alert(
            "settings.app-icon.error.title",
            isPresented: Binding(
                get: { iconErrorMessage != nil },
                set: { shouldShow in
                    if !shouldShow {
                        iconErrorMessage = nil
                    }
                }
            )
        ) {
            Button("common.ok", role: .cancel) {}
        } message: {
            Text(iconErrorMessage ?? "")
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
    }

    private func handleTap(icon: AlternateAppIcon, isLocked: Bool) {
        if isLocked {
            Task {
                await supportPurchaseStore.purchase()
            }
            return
        }

        guard icon != currentIcon, !isUpdatingIcon else { return }
        guard UIApplication.shared.supportsAlternateIcons else { return }

        isUpdatingIcon = true
        Task {
            defer { isUpdatingIcon = false }
            do {
                try await UIApplication.shared.setAlternateIconName(icon.iconName)
                currentIcon = AlternateAppIcon(alternateIconName: UIApplication.shared.alternateIconName)
            } catch {
                iconErrorMessage = error.localizedDescription
            }
        }
    }
}
