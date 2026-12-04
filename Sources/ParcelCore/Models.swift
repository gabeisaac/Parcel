import Foundation

public struct Computer: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var host: String
    public var user: String
    public var port: Int
    public var connectTimeoutSeconds: Int
    public var icon: String
    public var folder: String

    public init(
        id: UUID = UUID(),
        name: String,
        host: String,
        user: String,
        port: Int = 22,
        connectTimeoutSeconds: Int = 8,
        icon: String = ComputerIcon.pc.rawValue,
        folder: String = FolderRules.defaultFolder
    ) {
        self.id = id
        self.name = name
        self.host = host
        self.user = user
        self.port = port
        self.connectTimeoutSeconds = connectTimeoutSeconds
        self.icon = ComputerIcon.symbol(for: icon)
        self.folder = FolderRules.normalizedFolder(folder) ?? FolderRules.defaultFolder
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        host = try container.decodeIfPresent(String.self, forKey: .host) ?? ""
        user = try container.decodeIfPresent(String.self, forKey: .user) ?? ""
        port = try container.decodeIfPresent(Int.self, forKey: .port) ?? 22
        connectTimeoutSeconds = try container.decodeIfPresent(Int.self, forKey: .connectTimeoutSeconds) ?? 8
        icon = ComputerIcon.symbol(for: try container.decodeIfPresent(String.self, forKey: .icon) ?? "")
        let storedFolder = try container.decodeIfPresent(String.self, forKey: .folder) ?? ""
        folder = FolderRules.normalizedFolder(storedFolder) ?? FolderRules.defaultFolder
    }
}

public enum AppAppearance: String, Codable, Equatable, Sendable, CaseIterable {
    case system
    case light
    case dark

    public var title: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var appearance: AppAppearance
    public var showMenuBar: Bool

    public init(appearance: AppAppearance = .system, showMenuBar: Bool = true) {
        self.appearance = appearance
        self.showMenuBar = showMenuBar
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        appearance = try container.decodeIfPresent(AppAppearance.self, forKey: .appearance) ?? .system
        showMenuBar = try container.decodeIfPresent(Bool.self, forKey: .showMenuBar) ?? true
    }
}

public struct PersistedState: Codable, Equatable, Sendable {
    public var computers: [Computer]
    public var sshKeyPath: String
    public var settings: AppSettings

    public init(computers: [Computer] = [], sshKeyPath: String = "", settings: AppSettings = AppSettings()) {
        self.computers = computers
        self.sshKeyPath = sshKeyPath
        self.settings = settings
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        computers = try container.decodeIfPresent([Computer].self, forKey: .computers) ?? []
        sshKeyPath = try container.decodeIfPresent(String.self, forKey: .sshKeyPath) ?? ""
        settings = try container.decodeIfPresent(AppSettings.self, forKey: .settings) ?? AppSettings()
    }
}
