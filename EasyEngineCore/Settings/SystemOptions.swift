import Foundation

public struct SystemOptions: Codable, Equatable, Sendable {
    public enum MenuPopoverWidth: Int, Equatable, Sendable, CaseIterable {
        case compact = 280
        case small = 360
        case medium = 440
        case large = 520
        case extraLarge = 640
    }

    public enum MenuBarIconStyle: Int, Codable, Equatable, Sendable, CaseIterable {
        case style1 = 1
        case style2
        case style3
        case style4
        case style5
        case style6
        case style7
        case style8
        case style9
        case style10
        case style11
        case style12
    }

    public enum MenuBarIconScale: Int, Codable, Equatable, Sendable, CaseIterable {
        case percent100 = 100
        case percent110 = 110
        case percent120 = 120
        case percent130 = 130
        case percent140 = 140
        case percent150 = 150

        public var factor: CGFloat {
            CGFloat(rawValue) / Self.percentBase
        }

        private static let percentBase: CGFloat = 100
    }

    public var launchAtLogin: Bool
    public var showDockIcon: Bool
    public var grayMenuIcon: Bool
    public var showSettingsAtLaunch: Bool
    public var checkForUpdates: Bool
    public var menuPopoverWidth: MenuPopoverWidth
    public var menuBarIconStyle: MenuBarIconStyle
    public var menuBarIconScale: MenuBarIconScale
    public var hideIMECompositionUnderline: Bool
    public var inputBackend: InputBackend

    public init(
        launchAtLogin: Bool = false,
        showDockIcon: Bool = false,
        grayMenuIcon: Bool = false,
        showSettingsAtLaunch: Bool = false,
        checkForUpdates: Bool = true,
        menuPopoverWidth: MenuPopoverWidth = .small,
        menuBarIconStyle: MenuBarIconStyle = .style9,
        menuBarIconScale: MenuBarIconScale = .percent130,
        hideIMECompositionUnderline: Bool = false,
        inputBackend: InputBackend = .accessibility
    ) {
        self.launchAtLogin = launchAtLogin
        self.showDockIcon = showDockIcon
        self.grayMenuIcon = grayMenuIcon
        self.showSettingsAtLaunch = showSettingsAtLaunch
        self.checkForUpdates = checkForUpdates
        self.menuPopoverWidth = menuPopoverWidth
        self.menuBarIconStyle = menuBarIconStyle
        self.menuBarIconScale = menuBarIconScale
        self.hideIMECompositionUnderline = hideIMECompositionUnderline
        self.inputBackend = inputBackend
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        launchAtLogin = try container.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? false
        showDockIcon = try container.decodeIfPresent(Bool.self, forKey: .showDockIcon) ?? false
        grayMenuIcon = try container.decodeIfPresent(Bool.self, forKey: .grayMenuIcon) ?? false
        showSettingsAtLaunch = try container.decodeIfPresent(Bool.self, forKey: .showSettingsAtLaunch) ?? false
        checkForUpdates = try container.decodeIfPresent(Bool.self, forKey: .checkForUpdates) ?? true
        menuPopoverWidth = try container.decodeIfPresent(MenuPopoverWidth.self, forKey: .menuPopoverWidth) ?? .small
        menuBarIconStyle = try container.decodeIfPresent(MenuBarIconStyle.self, forKey: .menuBarIconStyle) ?? .style9
        menuBarIconScale = try container.decodeIfPresent(MenuBarIconScale.self, forKey: .menuBarIconScale) ?? .percent130
        hideIMECompositionUnderline = try container.decodeIfPresent(Bool.self, forKey: .hideIMECompositionUnderline) ?? false
        inputBackend = try container.decodeIfPresent(InputBackend.self, forKey: .inputBackend) ?? .accessibility
    }

    private enum CodingKeys: String, CodingKey {
        case launchAtLogin
        case showDockIcon
        case grayMenuIcon
        case showSettingsAtLaunch
        case checkForUpdates
        case menuPopoverWidth
        case menuBarIconStyle
        case menuBarIconScale
        case hideIMECompositionUnderline
        case inputBackend
    }
}

extension SystemOptions.MenuPopoverWidth: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let rawValue = try container.decode(Int.self)
        switch rawValue {
        case 280: self = .compact
        case 360: self = .small
        case 420, 440: self = .medium
        case 520: self = .large
        case 640: self = .extraLarge
        default:
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid MenuPopoverWidth raw value: \(rawValue)"
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}
