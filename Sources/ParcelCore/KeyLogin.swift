import CryptoKit
import Foundation

public enum KeyMaterial {
    public static func isInstallablePublicKey(_ line: String) -> Bool {
        wholeMatch(publicKeyRegex, line)
    }

    public static func authorizedKeysCommand(publicKeyLine: String) -> String? {
        guard isInstallablePublicKey(publicKeyLine) else { return nil }
        return """
        umask 077; mkdir -p "$HOME/.ssh" && chmod 700 "$HOME/.ssh" && touch "$HOME/.ssh/authorized_keys" && chmod 600 "$HOME/.ssh/authorized_keys" && grep -qxF '\(publicKeyLine)' "$HOME/.ssh/authorized_keys" || printf '%s\n' '\(publicKeyLine)' >> "$HOME/.ssh/authorized_keys"
        """
    }

    public static func revokeAuthorizedKeyCommand(publicKeyLine: String) -> String? {
        guard isInstallablePublicKey(publicKeyLine) else { return nil }
        return """
        umask 077; keyfile="$HOME/.ssh/authorized_keys"; [ -f "$keyfile" ] || exit 0; tmp="$(mktemp)" && { grep -vxF '\(publicKeyLine)' "$keyfile" > "$tmp" || true; } && chmod 600 "$tmp" && mv "$tmp" "$keyfile"
        """
    }

    private static let publicKeyPattern =
        #"^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp256|ecdsa-sha2-nistp384|ecdsa-sha2-nistp521) [A-Za-z0-9+/]+=*( [A-Za-z0-9@._-]{1,64})?$"#

    private static let publicKeyRegex = try! NSRegularExpression(pattern: publicKeyPattern)

    private static func wholeMatch(_ regex: NSRegularExpression, _ value: String) -> Bool {
        let range = NSRange(value.startIndex..., in: value)
        guard let match = regex.firstMatch(in: value, options: [], range: range) else { return false }
        return match.range == range
    }
}

public enum KeyLoginError: Error, Equatable, CustomStringConvertible {
    case couldNotCreateKey
    case couldNotReadKey

    public var description: String {
        switch self {
        case .couldNotCreateKey:
            return "Couldn't create an SSH key."
        case .couldNotReadKey:
            return "Couldn't read the SSH key."
        }
    }
}

public enum ManagedKey {
    public static let fileName = "id_ed25519"

    public static func loadOrCreate(in directory: URL) throws -> (privateKeyPath: String, publicKeyLine: String) {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let privateURL = directory.appendingPathComponent(fileName)
        let publicURL = privateURL.appendingPathExtension("pub")
        if !FileManager.default.fileExists(atPath: privateURL.path) {
            let key = Curve25519.Signing.PrivateKey()
            let pem = Ed25519OpenSSH.privateKeyPEM(key, comment: "parcel")
            let line = Ed25519OpenSSH.publicKeyLine(key, comment: "parcel")
            guard KeyMaterial.isInstallablePublicKey(line) else { throw KeyLoginError.couldNotCreateKey }
            try Data(pem.utf8).write(to: privateURL, options: .atomic)
            try Data((line + "\n").utf8).write(to: publicURL, options: .atomic)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: privateURL.path)
        let text = try String(contentsOf: publicURL, encoding: .utf8)
        guard let line = text.split(whereSeparator: \.isNewline).first.map(String.init),
              KeyMaterial.isInstallablePublicKey(line) else {
            throw KeyLoginError.couldNotReadKey
        }
        return (privateURL.path, line)
    }

    public static func publicKeyLine(at path: String) throws -> String {
        let publicURL = URL(fileURLWithPath: path).appendingPathExtension("pub")
        let text = try String(contentsOf: publicURL, encoding: .utf8)
        guard let line = text.split(whereSeparator: \.isNewline).first.map(String.init),
              KeyMaterial.isInstallablePublicKey(line) else {
            throw KeyLoginError.couldNotReadKey
        }
        return line
    }
}
