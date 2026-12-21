import SwiftUI
import Env

extension AppLockBiometry {
    var settingsToggleTitleKey: LocalizedStringKey {
        switch self {
        case .faceID:
            return "settings.app-lock.face-id"
        case .touchID:
            return "settings.app-lock.touch-id"
        case .opticID:
            return "settings.app-lock.optic-id"
        case .passcode:
            return "settings.app-lock.passcode"
        case .unavailable:
            return "settings.app-lock.generic"
        }
    }

    var unlockButtonTitleKey: LocalizedStringKey {
        switch self {
        case .faceID:
            return "app-lock.unlock.face-id"
        case .touchID:
            return "app-lock.unlock.touch-id"
        case .opticID:
            return "app-lock.unlock.optic-id"
        case .passcode:
            return "app-lock.unlock.passcode"
        case .unavailable:
            return "app-lock.unlock.generic"
        }
    }
}

extension AppLockTimeout {
    var localizedTitleKey: LocalizedStringKey {
        switch self {
        case .immediately:
            return "settings.app-lock.timeout.immediately"
        case .oneMinute:
            return "settings.app-lock.timeout.1m"
        case .fiveMinutes:
            return "settings.app-lock.timeout.5m"
        case .fifteenMinutes:
            return "settings.app-lock.timeout.15m"
        case .oneHour:
            return "settings.app-lock.timeout.1h"
        }
    }
}

@MainActor
struct AppLockOverlayView: View {
    @Environment(AppLockManager.self) private var appLockManager

    var body: some View {
        ZStack {
            Color(.systemBackground)
                .ignoresSafeArea()

            VStack(spacing: 20) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 36, weight: .semibold))
                    .foregroundStyle(.tint)
                    .frame(width: 76, height: 76)
                    .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .accessibilityHidden(true)

                if appLockManager.isLocked {
                    Text("app-lock.locked")
                        .font(.title2.weight(.semibold))

                    if let errorMessage = appLockManager.errorMessage {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                    }

                    Button {
                        Task {
                            await appLockManager.unlock(
                                reason: NSLocalizedString("settings.app-lock.reason.unlock", comment: "")
                            )
                        }
                    } label: {
                        Label(
                            appLockManager.biometry.unlockButtonTitleKey,
                            systemImage: appLockManager.biometry.systemImage
                        )
                        .fontWeight(.semibold)
                        .padding(.horizontal, 8)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(appLockManager.isAuthenticating)
                    .padding(.top, 8)
                }
            }
            .padding()
        }
    }
}
