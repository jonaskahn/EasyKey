import Foundation

/// Read-only view of the shared settings file.
///
/// The host application is the only writer; this watcher exists so the input
/// method picks up preference changes without polling and without ever writing
/// (or racing) the settings document. Reads happen on directory events and on
/// explicit reload, never per keystroke.
@MainActor
public final class InputMethodSettingsReader {
    public static let watchQueue = DispatchQueue(
        label: "one.ifelse.easykey.inputmethod-settings-watch",
        qos: .utility
    )

    public private(set) var settings: EasyKeySettings
    public var onChange: ((EasyKeySettings) -> Void)?

    /// True once a real document has been read. `settings` falls back to
    /// `.defaults` when the file is missing or malformed, and that default says
    /// `inputBackend = .accessibility` — so callers must not read a fallback as
    /// "the user switched back to Accessibility".
    public private(set) var hasLoadedSnapshot = false

    private let fileURL: URL
    private let directoryURL: URL
    private var source: DispatchSourceFileSystemObject?
    private var generation = 0
    private var isWatching = false

    public init(fileURL: URL = SettingsRepository.defaultFileURL) {
        self.fileURL = fileURL
        directoryURL = fileURL.deletingLastPathComponent()
        let snapshot = Self.loadSnapshot(at: fileURL)
        settings = snapshot ?? .defaults
        hasLoadedSnapshot = snapshot != nil
    }

    deinit {
        source?.cancel()
    }

    public func start() {
        guard !isWatching else { return }
        reload()
        isWatching = true
        startWatchingDirectory()
    }

    /// Re-reads the current file. Malformed, missing, or future-schema content
    /// keeps the last valid snapshot so a transient write cannot reset the
    /// user's typing behavior.
    public func reload() {
        if let snapshot = Self.loadSnapshot(at: fileURL) {
            publish(snapshot)
        }
    }

    public func stop() {
        guard isWatching || source != nil else { return }
        isWatching = false
        generation &+= 1
        source?.cancel()
        source = nil
    }

    private func startWatchingDirectory() {
        // Settings are written atomically (temp file + rename), so the file
        // descriptor itself is replaced; the containing directory is stable.
        let descriptor = open(directoryURL.path, O_EVTONLY)
        guard descriptor >= 0 else {
            AppLog.error(
                .settings,
                "Input method could not watch settings directory: \(String(cString: strerror(errno)))"
            )
            return
        }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .rename, .extend],
            queue: Self.watchQueue
        )
        source.setEventHandler { [weak self] in
            // The source fires on the utility queue; hop to the main actor
            // before touching published state.
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.handleDirectoryEvent()
                }
            }
        }
        source.setCancelHandler {
            close(descriptor)
        }
        source.resume()
        self.source = source
    }

    private func handleDirectoryEvent() {
        guard isWatching else { return }
        reload()
    }

    private func publish(_ newSettings: EasyKeySettings) {
        hasLoadedSnapshot = true
        guard newSettings != settings else { return }
        settings = newSettings
        onChange?(newSettings)
    }

    private nonisolated static func loadSnapshot(at url: URL) -> EasyKeySettings? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return SettingsRepository.decode(data)
    }
}
