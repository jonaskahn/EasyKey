import AppKit
import EasyEngineCore

/// Renders and caches status-bar images. Extracted from `StatusItemController`
/// so native/legacy title switching stays readable and each type stays small.
@MainActor
enum StatusItemIconRenderer {
    static func tintedSystemImage(
        named systemName: String,
        color: NSColor,
        appearance: NSAppearance,
        scale: CGFloat
    ) -> NSImage? {
        guard let symbol = NSImage(systemSymbolName: systemName, accessibilityDescription: "EasyKey") else {
            return nil
        }
        let configured =
            symbol.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 14 * scale, weight: .regular))
                ?? symbol
        let size = NSSize(width: 18 * scale, height: 18 * scale)

        let rendered = NSImage(size: size, flipped: false) { bounds in
            appearance.performAsCurrentDrawingAppearance {
                let drawSize = configured.size
                let drawRect = NSRect(
                    x: (bounds.width - drawSize.width) / 2,
                    y: (bounds.height - drawSize.height) / 2,
                    width: drawSize.width,
                    height: drawSize.height
                )
                configured.draw(in: drawRect)
                color.set()
                bounds.fill(using: .sourceAtop)
            }
            return true
        }
        rendered.isTemplate = false
        return rendered
    }

    /// Shared rectangular logo used by both native surfaces: the installed
    /// Input Source icon and the app's status item. Monochrome by design, so
    /// `grayMenuIcon` and `menuBarIconStyle` do not apply. Returns nil when the
    /// bundled PDF is missing rather than substituting a generic glyph.
    static func nativeInputSourceImage(scale: CGFloat) -> NSImage? {
        guard let pdfURL = Bundle.main.url(forResource: "EasyKeyInputSourceTemplate", withExtension: "pdf"),
              let image = NSImage(contentsOf: pdfURL)
        else { return nil }
        image.size = NSSize(width: 24 * scale, height: 16 * scale)
        image.isTemplate = true
        return image
    }

    static func menuBarImage(
        named name: String,
        asTemplate: Bool,
        appearance: NSAppearance,
        scale: CGFloat
    ) -> NSImage? {
        guard let base = NSImage(named: name) else { return nil }
        let size = NSSize(width: 18 * scale, height: 18 * scale)

        if asTemplate {
            let image = base.copy() as? NSImage ?? base
            image.size = size
            image.isTemplate = true
            return image
        }

        let rendered = NSImage(size: size, flipped: false) { rect in
            appearance.performAsCurrentDrawingAppearance {
                base.draw(in: rect)
            }
            return true
        }
        rendered.isTemplate = false
        return rendered
    }
}
