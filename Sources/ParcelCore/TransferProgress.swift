import Foundation

public enum TransferProgress {
    public static func percent(sent: UInt64, total: UInt64) -> Int {
        guard total > 0, sent < total else { return 100 }
        return Int((sent * 100) / total)
    }

    public static func status(_ action: String, name: String, sent: UInt64, total: UInt64) -> String {
        "\(action) \(name) · \(percent(sent: sent, total: total))%"
    }
}
