import AppKit
import EasyEngineCore
import InputMethodKit

/// Standalone InputMethodKit server. The bundle is installed into
/// ~/Library/Input Methods/, so it must run without the host app: it reads the
/// shared settings file directly and exits loudly if the server cannot start
/// rather than lingering as an inert process.
@main
enum EasyKeyInputMethodMain {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let settingsReader = InputMethodSettingsReader()
        settingsReader.start()

        var server: IMKServer?
        server = IMKServer(
            name: AppIdentifiers.inputMethodConnection,
            bundleIdentifier: AppIdentifiers.inputMethod
        )
        guard server != nil else {
            FileHandle.standardError.write(
                Data("EasyKey input method failed to start its server.\n".utf8)
            )
            exit(EXIT_FAILURE)
        }
        withExtendedLifetime(server) {
            app.run()
        }
    }
}
