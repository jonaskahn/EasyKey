import AppKit
import EasyEngineCore
import SwiftUI

/// Native input-method setup and observed status.
///
/// The status reflects a live Text Input Sources query, not an optimistic
/// "installed" flag: registration may require a logout/login before macOS
/// enumerates the source.
struct NativeInputMethodSetupView: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject private var localization = LocalizationStore.shared

    private var manager: InputMethodManager {
        coordinator.inputMethodManager
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(statusTitle)
                    .accessibilityIdentifier("NativeInputMethodStatus")
                Spacer()
                Button(localization.string(.nativeSetupInstall)) {
                    Task { await coordinator.setInputBackend(.nativeIME) }
                }
                .disabled(manager.isTransitioning)
                .accessibilityIdentifier("InstallNativeInputMethod")

                Button(localization.string(.nativeSetupRetry)) {
                    Task { await manager.retrySetup() }
                }
                .disabled(manager.isTransitioning)

                Button(localization.string(.nativeSetupOpenKeyboard)) {
                    openKeyboardSettings()
                }
                .buttonStyle(.link)
            }

            if case let .failed(message) = manager.setupState {
                Text(localization.format(.nativeSetupError, message))
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("InputMethodSetupError")
            } else {
                Text(localization.string(.nativeSetupExplanation))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var statusTitle: String {
        switch manager.setupState {
        case .selected:
            localization.string(.nativeSetupSelected)
        case .needsLogin:
            localization.string(.nativeSetupNeedsLogin)
        case .installedButUnselected, .updating:
            localization.string(.nativeSetupInstalledUnselected)
        case .notInstalled:
            localization.string(.nativeSetupNotInstalled)
        case let .failed(message):
            localization.format(.nativeSetupError, message)
        }
    }

    private func openKeyboardSettings() {
        guard let url = Self.keyboardSettingsURL else { return }
        NSWorkspace.shared.open(url)
    }

    /// The System Settings deep link opened by the setup button. Kept as a
    /// constant so its shape is testable without launching System Settings.
    static let keyboardSettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension"
    )
}
