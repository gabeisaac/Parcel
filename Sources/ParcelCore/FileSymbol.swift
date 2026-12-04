import Foundation

public enum FileMark: Equatable, Sendable {
    case symbol(String)
    case letters(String)
}

public enum FileSymbol {
    /// A mark for a file or folder. Letters are used when a symbol would not say what the file is.
    public static func mark(isDirectory: Bool, name: String) -> FileMark {
        if isDirectory { return .symbol("folder") }
        if let kind = FolderRules.archiveKind(name) {
            switch kind {
            case .zip: return .letters("ZIP")
            case .sevenZip: return .letters("7Z")
            case .rar: return .letters("RAR")
            case .gzip: return .letters("GZ")
            case .bzip2: return .letters("BZ")
            case .xz: return .letters("XZ")
            case .tar, .tarGz, .tarBz2, .tarXz: return .letters("TAR")
            }
        }
        switch fileExtension(of: name) {
        case "pdf":
            return .letters("PDF")
        case "jpg", "jpeg", "png", "gif", "heic", "heif", "webp", "tif", "tiff", "bmp", "ico", "raw", "cr2", "nef", "arw", "dng", "psd", "svg":
            return .symbol("photo.fill")
        case "mp4", "m4v", "mov", "mkv", "avi", "webm", "wmv", "flv", "mpeg", "mpg", "3gp":
            return .symbol("film.fill")
        case "mp3", "m4a", "aac", "wav", "aiff", "aif", "flac", "ogg", "opus", "wma", "mid", "midi":
            return .symbol("music.note")
        case "txt", "md", "markdown", "rst", "log", "rtf":
            return .symbol("doc.text.fill")
        case "doc", "docx", "odt", "pages":
            return .symbol("doc.fill")
        case "xls", "xlsx", "csv", "tsv", "numbers", "ods":
            return .symbol("tablecells.fill")
        case "ppt", "pptx", "key", "odp":
            return .symbol("rectangle.stack.fill")
        case "html", "htm", "css", "scss", "less":
            return .symbol("globe")
        case "json", "xml", "yaml", "yml", "toml", "plist", "swift", "m", "mm", "h", "c", "cc", "cpp", "hpp", "js", "jsx", "ts", "tsx", "py", "rb", "go", "rs", "java", "kt", "cs", "php", "lua", "sql":
            return .symbol("curlybraces")
        case "sh", "bash", "zsh", "command":
            return .symbol("terminal.fill")
        case "ttf", "otf", "woff", "woff2":
            return .symbol("textformat")
        case "dmg", "iso", "img":
            return .symbol("opticaldisc.fill")
        case "pkg", "msi", "deb", "rpm", "apk", "ipa", "cab":
            return .symbol("shippingbox.fill")
        case "epub", "mobi", "azw", "azw3":
            return .symbol("book.closed.fill")
        case "eml", "msg":
            return .symbol("envelope.fill")
        case "ics":
            return .symbol("calendar")
        case "vcf":
            return .symbol("person.crop.rectangle.fill")
        case "srt", "vtt", "ass":
            return .symbol("captions.bubble.fill")
        case "obj", "stl", "usdz", "fbx", "glb", "gltf", "blend":
            return .symbol("cube.fill")
        case "ai", "sketch", "fig":
            return .symbol("paintbrush.fill")
        case "pem", "crt", "cer", "p12", "pfx":
            return .symbol("lock.fill")
        default:
            return .symbol("doc.fill")
        }
    }

    private static func fileExtension(of name: String) -> String {
        guard let dot = name.lastIndex(of: ".") else { return "" }
        let suffix = name[name.index(after: dot)...]
        guard !suffix.isEmpty, !suffix.contains("/") else { return "" }
        return suffix.lowercased()
    }
}
