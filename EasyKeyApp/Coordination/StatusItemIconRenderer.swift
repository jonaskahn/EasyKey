import AppKit
import EasyEngineCore

/// Renders and caches status-bar images. Extracted from `StatusItemController`
/// so native/legacy title switching stays readable and each type stays small.
@MainActor
enum StatusItemIconRenderer {
    /// Native-mode app launcher: the actual flowing EasyKey monogram cut out
    /// of its app tile, not the Vi badge used by macOS's input-source menu.
    /// AppKit tints this template for light and dark menu bars.
    ///
    /// Drawn from a purpose-built single-ink SVG rather than the colored
    /// `AppIcon.icns`: a template tint of full-color art collapses to a grey
    /// blob. Native mode ignores `menuBarIconStyle`/`grayMenuIcon` by design;
    /// only the scale applies.
    static func nativeMenuBarImage(scale: CGFloat) -> NSImage? {
        guard let base = NSImage(named: "MenuBarAppTile") else { return nil }
        let image = base.copy() as? NSImage ?? base
        image.size = NSSize(width: 18 * scale, height: 18 * scale)
        image.isTemplate = true
        return image
    }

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
