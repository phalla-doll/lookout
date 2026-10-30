import Foundation

public enum SocketParser {
    public static func parse(_ data: Data) -> [Int32: [SocketRecord]] {
        var results: [Int32: Set<SocketRecord>] = [:]
        var pid: Int32?, family = "", proto = "", address: String?, state: String?
        func emit() {
            guard let pid, let address, let transport = SocketRecord.Transport(rawValue: proto),
                  transport == .udp || state == "LISTEN" else { return }
            let local = transport == .udp ? String(address.components(separatedBy: "->").first ?? address) : address
            guard let endpoint = endpoint(local) else { return }
            results[pid, default: []].insert(SocketRecord(transport: transport, family: family, address: endpoint.0, port: endpoint.1))
        }
        for token in data.split(separator: 0) {
            for fieldData in token.split(separator: 10, omittingEmptySubsequences: true) {
                let field = String(decoding: fieldData, as: UTF8.self)
                guard let key = field.first else { continue }
                let value = String(field.dropFirst())
                switch key {
                case "p": emit(); pid = Int32(value); family = ""; proto = ""; address = nil; state = nil
                case "f": emit(); family = ""; proto = ""; address = nil; state = nil
                case "t": family = value
                case "P": proto = value
                case "n": address = value
                case "T": if value.hasPrefix("ST=") { state = String(value.dropFirst(3)) }
                default: break
                }
            }
        }
        emit()
        return results.mapValues { $0.sorted { $0.id < $1.id } }
    }

    static func endpoint(_ raw: String) -> (String, Int)? {
        guard !raw.contains("->"), let colon = raw.lastIndex(of: ":"),
              let port = Int(raw[raw.index(after: colon)...]), (1...65535).contains(port) else { return nil }
        var address = String(raw[..<colon])
        if address.hasPrefix("[") && address.hasSuffix("]") { address = String(address.dropFirst().dropLast()) }
        guard !address.isEmpty else { return nil }
        return (address, port)
    }
}
