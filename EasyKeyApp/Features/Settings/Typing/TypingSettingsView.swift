import AppKit
import EasyEngineCore
import EasyKeyKit
import SwiftUI

struct TypingSettingsView: View {
    @ObservedObject var settingsStore: SettingsStore
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject private var localization = LocalizationStore.shared

    private var nativeMode: Bool {
        settingsStore.settings.system.inputBackend == .nativeIME || !coordinator.inputCapabilities.allowsAccessibilityFeatures
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 20) {
                    ForEach(InputBackend.allCases, id: \.self) { backend in
                        Toggle(isOn: Binding(
                            get: { settingsStore.settings.system.inputBackend == backend },
                            set: { selected in
                                guard selected else { return }
                                Task { await coordinator.setInputBackend(backend) }
                            }
                        )) {
                            Text(localization.string(backend == .accessibility ? .backendAccessibility : .backendNative))
                        }
                        .toggleStyle(.checkbox)
                        .accessibilityIdentifier("InputBackend-\(backend.rawValue)")
                    }
                }
                .disabled(coordinator.inputMethodManager.isTransitioning)

                if settingsStore.settings.system.inputBackend == .nativeIME {
                    settingToggle(
                        .hideIMECompositionUnderline,
                        description: .hideIMECompositionUnderlineDescription,
                        isOn: setting(\.system.hideIMECompositionUnderline)
                    )
                    .toggleStyle(.checkbox)
                    .accessibilityIdentifier("HideIMECompositionUnderline")
                    NativeInputMethodSetupView(coordinator: coordinator)
                }
            } header: {
                Text(localization.string(.backendTitle))
            }

            Section {
                Picker(selection: Binding(
                    get: { nativeMode ? .vietnamese : settingsStore.settings.input.language },
                    set: { coordinator.setLanguage($0) }
                )) {
                    ForEach(InputLanguage.allCases, id: \.self) { language in
                        Text(localization.displayName(for: language)).tag(language)
                    }
                } label: {
                    SettingsControlLabel(
                        title: localization.string(.typingLanguage),
                        description: localization.string(.typingLanguageDescription)
                    )
                }
                .disabled(nativeMode)
                .accessibilityIdentifier("TypingLanguagePicker")
                if nativeMode {
                    Text(localization.string(.nativeVietnameseOnly))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Picker(selection: setting(\.input.inputMethod)) {
                    ForEach(InputMethod.allCases, id: \.self) { method in
                        Text(localization.displayName(for: method)).tag(method)
                    }
                } label: {
                    SettingsControlLabel(
                        title: localization.string(.typingInputMethod),
                        description: localization.string(.typingInputMethodDescription)
                    )
                }
                ShortcutRecorder(
                    label: localization.string(.typingSwitchLanguage),
                    description: shortcutDescription(.typingSwitchLanguageDescription),
                    shortcut: setting(\.input.switchShortcut)
                )
                .accessibilityIdentifier("TypingSwitchLanguageRecorder")
                .disabled(!coordinator.inputCapabilities.allowsAccessibilityFeatures)
            } header: {
                Text(localization.string(.typingActiveInput))
            }

            Section {
                Picker(selection: setting(\.typing.toneStyle)) {
                    ForEach(ToneStyle.allCases, id: \.self) { style in
                        Text(localization.displayName(for: style)).tag(style)
                    }
                } label: {
                    SettingsControlLabel(
                        title: localization.string(.typingToneStyle),
                        description: localization.string(.typingToneStyleDescription)
                    )
                }
                settingToggle(
                    .typingSpellCheck,
                    description: .typingSpellCheckDescription,
                    isOn: setting(\.typing.spellCheck)
                )
                settingToggle(
                    .typingLiveConfidenceScoring,
                    description: .typingLiveConfidenceScoringDescription,
                    isOn: setting(\.typing.liveConfidenceScoring)
                )
                settingToggle(
                    .typingIOSUniKeyLikeMode,
                    description: .typingIOSUniKeyLikeModeDescription,
                    isOn: setting(\.typing.iosUniKeyLikeMode)
                )
                settingToggle(
                    .typingIgnoreFunctionKeys,
                    description: coordinator.inputCapabilities.allowsAccessibilityFeatures
                        ? L10nKey.typingIgnoreFunctionKeysDescription
                        : .backendUnavailableReason,
                    isOn: setting(\.typing.ignoreFunctionKeys)
                )
                .accessibilityIdentifier("TypingIgnoreFunctionKeysToggle")
                .disabled(!coordinator.inputCapabilities.allowsAccessibilityFeatures)
                settingToggle(
                    .typingRestoreInvalidWord,
                    description: .typingRestoreInvalidWordDescription,
                    isOn: setting(\.typing.restoreInvalidWord)
                )
                settingToggle(
                    .typingLiteralTechnicalTokens,
                    description: .typingLiteralTechnicalTokensDescription,
                    isOn: setting(\.typing.literalTechnicalTokens)
                )
                settingToggle(
                    .typingQuickTelexConsonants,
                    description: .typingQuickTelexConsonantsDescription,
                    isOn: setting(\.typing.quickTelexConsonants)
                )
                settingToggle(
                    .typingUppercaseFirstCharacter,
                    description: .typingUppercaseFirstCharacterDescription,
                    isOn: setting(\.typing.uppercaseFirstCharacter)
                )
            } header: {
                Text(localization.string(.typingTypingOptions))
            }
            .toggleStyle(.switch)

            Section {
                settingToggle(
                    .typingStandaloneW,
                    description: .typingStandaloneWDescription,
                    isOn: setting(\.typing.standaloneWShortcut)
                )
                settingToggle(
                    .typingBracketShortcuts,
                    description: .typingBracketShortcutsDescription,
                    isOn: setting(\.typing.bracketShortcuts)
                )
                ShortcutRecorder(
                    label: localization.string(.typingRestoreWordShortcut),
                    description: shortcutDescription(.typingRestoreWordShortcutDescription),
                    shortcut: setting(\.typing.restoreWordShortcut)
                )
                .accessibilityIdentifier("TypingRestoreWordRecorder")
                .disabled(!coordinator.inputCapabilities.allowsAccessibilityFeatures)
            }
            .toggleStyle(.switch)
        }
        .formStyle(.grouped)
    }

    private func setting<T>(_ keyPath: WritableKeyPath<EasyKeySettings, T>) -> Binding<T> {
        settingsStore.binding(keyPath)
    }

    /// Shortcut descriptions double as the disabled explanation in IME mode.
    private func shortcutDescription(_ key: L10nKey) -> String {
        guard !coordinator.inputCapabilities.allowsAccessibilityFeatures else {
            return localization.string(key)
        }
        return localization.string(key) + " " + localization.string(.backendUnavailableReason)
    }

    private func settingToggle(_ title: L10nKey, description: L10nKey, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            SettingsControlLabel(title: localization.string(title), description: localization.string(description))
        }
    }
}
