import Foundation

public enum ArchiveKind: String, Equatable, Sendable {
    case zip
    case tar
    case tarGz
    case tarBz2
    case tarXz
    case gzip
    case bzip2
    case xz
    case sevenZip
    case rar
}

public enum ArchiveCommand {
    public static let missingUnzip = "This computer doesn't have unzip."

    /// Installs unzip with the password once. An empty password tries a passwordless install.
    public static func installUnzip(password: String) -> String {
        let quoted = shellQuote(password)
        return """
        set -f
        password=\(quoted)
        if command -v unzip >/dev/null 2>&1; then exit 0; fi
        if [ -n "$password" ]; then
          sudo_run() { printf '%s\\n' "$password" | sudo -S -p "" "$@"; }
        else
          sudo_run() { sudo -n "$@"; }
        fi
        if command -v apt-get >/dev/null 2>&1; then
          sudo_run env DEBIAN_FRONTEND=noninteractive apt-get install -y unzip >/dev/null
        elif command -v dnf >/dev/null 2>&1; then
          sudo_run dnf install -y unzip >/dev/null
        elif command -v yum >/dev/null 2>&1; then
          sudo_run yum install -y unzip >/dev/null
        elif command -v pacman >/dev/null 2>&1; then
          sudo_run pacman -S --noconfirm unzip >/dev/null
        elif command -v apk >/dev/null 2>&1; then
          sudo_run apk add unzip >/dev/null
        elif command -v brew >/dev/null 2>&1; then
          brew install unzip >/dev/null
        else
          echo "Parcel doesn't know how to install unzip on this computer." >&2
          exit 1
        fi
        command -v unzip >/dev/null 2>&1 || { echo "Couldn't install unzip." >&2; exit 1; }
        """
    }

    /// A shell command that extracts one archive into `folder` and refuses a path that would leave it.
    public static func extract(folder: String, file: String, kind: ArchiveKind) -> String? {
        guard let folder = FolderRules.normalizedFolder(folder),
              let file = FolderRules.fileName(file),
              FolderRules.archiveKind(file) == kind else { return nil }
        let expanded = FolderRules.expandedName(file, kind: kind) ?? ""
        if kind == .gzip || kind == .bzip2 || kind == .xz, expanded.isEmpty { return nil }
        return """
        set -f
        cd -- \(shellQuote(folder)) || { echo "Couldn't open that folder." >&2; exit 1; }
        file=\(shellQuote(file))
        kind=\(shellQuote(kind.rawValue))
        expanded=\(shellQuote(expanded))
        \(script)
        """
    }

    public static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static let script = """
    reject() { echo "$1" >&2; exit 1; }
    check_path() {
      p=$1
      while [ "${p%/}" != "$p" ]; do p=${p%/}; done
      [ -n "$p" ] || return 0
      case $p in
        /*) reject "That archive has a file outside this folder." ;;
      esac
      old=$IFS
      IFS=/
      set -- $p
      IFS=$old
      for part do
        case $part in
          ""|.) ;;
          ._*) ;;
          .*) reject "That archive has a file outside this folder." ;;
        esac
      done
    }
    list_and_check() {
      while IFS= read -r entry; do
        check_path "$entry"
      done
    }
    drop_metadata() {
      find . -depth \\( -name '__MACOSX' -o -name '_MACOSX' -o -name '._*' -o -name '.DS_Store' \\) -exec rm -rf {} + 2>/dev/null || true
    }
    tmp=$(mktemp)
    trap 'rm -f "$tmp"' EXIT
    case $kind in
      zip)
        command -v unzip >/dev/null 2>&1 || reject "\(ArchiveCommand.missingUnzip)"
        unzip -Z -1 -- "$file" > "$tmp" || reject "That file is not a zip archive."
        list_and_check < "$tmp"
        unzip -o -q -- "$file" >/dev/null || reject "Couldn't unzip $file."
        ;;
      tar|tarGz|tarBz2|tarXz)
        command -v tar >/dev/null 2>&1 || reject "This computer doesn't have tar."
        flags=
        case $kind in
          tarGz) flags=z ;;
          tarBz2) flags=j ;;
          tarXz) flags=J ;;
        esac
        tar -t${flags}f "$file" > "$tmp" || reject "That file is not an archive."
        list_and_check < "$tmp"
        tar -x${flags}f "$file" >/dev/null || reject "Couldn't unzip $file."
        ;;
      gzip|bzip2|xz)
        check_path "$expanded"
        case $kind in
          gzip) command -v gzip >/dev/null 2>&1 || reject "This computer doesn't have gzip."; gzip -dc -- "$file" > ".$expanded.parcel-partial" || { rm -f ".$expanded.parcel-partial"; reject "Couldn't unzip $file."; } ;;
          bzip2) command -v bzip2 >/dev/null 2>&1 || reject "This computer doesn't have bzip2."; bzip2 -dc -- "$file" > ".$expanded.parcel-partial" || { rm -f ".$expanded.parcel-partial"; reject "Couldn't unzip $file."; } ;;
          xz) command -v xz >/dev/null 2>&1 || reject "This computer doesn't have xz."; xz -dc -- "$file" > ".$expanded.parcel-partial" || { rm -f ".$expanded.parcel-partial"; reject "Couldn't unzip $file."; } ;;
        esac
        mv -f ".$expanded.parcel-partial" "$expanded"
        ;;
      sevenZip)
        command -v 7z >/dev/null 2>&1 || reject "This computer doesn't have 7z."
        7z l -slt -- "$file" > "$tmp" || reject "That file is not a 7z archive."
        while IFS= read -r line; do
          case $line in
            "Path = "*) check_path "${line#Path = }" ;;
          esac
        done < "$tmp"
        7z x -y -o. -- "$file" >/dev/null || reject "Couldn't unzip $file."
        ;;
      rar)
        if command -v unrar >/dev/null 2>&1; then
          unrar lb "$file" > "$tmp" || reject "That file is not a rar archive."
          list_and_check < "$tmp"
          unrar x -o+ "$file" >/dev/null || reject "Couldn't unzip $file."
        else
          reject "This computer doesn't have unrar."
        fi
        ;;
      *)
        reject "Parcel can't unzip that file."
        ;;
    esac
    drop_metadata
    """
}

extension ArchiveCommand {
    /// Packs one folder into a temporary archive outside the Parcel folder.
    public static func packFolder(folder: String, name: String, archive: String) -> String? {
        guard let folder = FolderRules.normalizedFolder(folder),
              let name = FolderRules.fileName(name),
              temporaryArchive(archive) != nil else { return nil }
        let quotedArchive = shellQuote(archive)
        return """
        set -f
        command -v tar >/dev/null 2>&1 || { echo "This computer doesn't have tar." >&2; exit 1; }
        cd -- \(shellQuote(folder)) || { echo "Couldn't open that folder." >&2; exit 1; }
        rm -f -- \(quotedArchive)
        tar -czf \(quotedArchive) -- \(shellQuote(name)) || { rm -f -- \(quotedArchive); echo "Couldn't download that folder." >&2; exit 1; }
        """
    }

    /// Removes the temporary archive created for a folder download.
    public static func removeTemporaryArchive(_ archive: String) -> String? {
        guard temporaryArchive(archive) != nil else { return nil }
        return """
        set -f
        rm -f -- \(shellQuote(archive))
        """
    }

    /// Only the archives Parcel itself creates under /tmp.
    public static func temporaryArchive(_ path: String) -> String? {
        let pattern = #"^/tmp/parcel-download-[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\.tar\.gz$"#
        guard path.range(of: pattern, options: .regularExpression) != nil else { return nil }
        return path
    }

    /// Removes one folder inside the home directory. A symlink is removed without following it.
    public static func removeFolder(path: String) -> String? {
        guard let path = FolderRules.normalizedFolder(path) else { return nil }
        return """
        set -f
        rm -rf -- \(shellQuote(path))
        """
    }
}
