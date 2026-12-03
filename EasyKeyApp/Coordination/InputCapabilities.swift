import EasyEngineCore

/// Effective availability derived from the selected backend and the live macOS
/// input source. Permission alone never re-enables the legacy pipeline: with
/// the native source selected, every Accessibility-dependent operation stays
/// unavailable even when the process is already trusted.
struct InputCapabilities: Equatable {
    var backend: InputBackend
    /// True when EasyKey's InputMethodKit source is the current keyboard
    /// input source.
    var nativeSourceSelected: Bool

    init(backend: InputBackend, nativeSourceSelected: Bool = false) {
        self.backend = backend
        self.nativeSourceSelected = nativeSourceSelected
    }

    var isNative: Bool {
        backend == .nativeIME
    }

    /// Event taps, synthetic keystrokes, selected-text capture and macro
    /// expansion are all gated on this value.
    var allowsAccessibilityFeatures: Bool {
        backend == .accessibility && !nativeSourceSelected
    }

    /// Clipboard remains permission-free, but selection actions degrade to
    /// copy-only whenever paste synthesis would be required.
    var allowsPerAppSettings: Bool {
        allowsAccessibilityFeatures
    }

    var allowsSyntheticPaste: Bool {
        allowsAccessibilityFeatures
    }
}
