import Foundation

/// The address of a computer, safe to copy onto the phone. It has no password and no key.
public struct PairCard: Equatable, Sendable {
    public var name: String
    public var host: String
    public var user: String
    public var port: Int
    public var folder: String

    public init?(name: String, host: String, user: String, port: Int, folder: String) {
        let computer = Computer(name: name, host: host, user: user, port: port, folder: folder)
        guard Validation.computerMessage(computer) == nil else { return nil }
        self.name = computer.name
        self.host = computer.host
        self.user = computer.user
        self.port = computer.port
        self.folder = computer.folder
    }

    public init?(computer: Computer) {
        self.init(
            name: computer.name,
            host: computer.host,
            user: computer.user,
            port: computer.port,
            folder: computer.folder
        )
    }

    public init?(line: String) {
        let trimmed = Validation.trimmed(line)
        guard let components = URLComponents(string: trimmed),
              components.scheme == "parcel",
              components.host == "pair" else { return nil }
        let items = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        guard let port = Int(items["port"] ?? "") else { return nil }
        self.init(
            name: items["name"] ?? "",
            host: items["host"] ?? "",
            user: items["user"] ?? "",
            port: port,
            folder: items["folder"] ?? ""
        )
    }

    public var line: String {
        var components = URLComponents()
        components.scheme = "parcel"
        components.host = "pair"
        components.queryItems = [
            URLQueryItem(name: "name", value: name),
            URLQueryItem(name: "host", value: host),
            URLQueryItem(name: "user", value: user),
            URLQueryItem(name: "port", value: String(port)),
            URLQueryItem(name: "folder", value: folder)
        ]
        return components.string ?? ""
    }

    public var computer: Computer {
        Computer(name: name, host: host, user: user, port: port, folder: folder)
    }
}
