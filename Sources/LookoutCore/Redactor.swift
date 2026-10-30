import Foundation

public enum CommandRedactor {
    private static let secretNames: Set<String> = ["token", "accesstoken", "refreshtoken", "authtoken", "apikey", "secret", "clientsecret", "password", "passwd"]
    private static let headerNames: Set<String> = ["authorization", "proxyauthorization", "xapikey", "cookie"]
    private static func normalized(_ name: String) -> String { name.lowercased().filter(\.isLetter) }
    private static func isSecret(_ name: String) -> Bool { secretNames.contains(normalized(name)) }

    /// Receives structured argv only. Unknown shell programs are deliberately unavailable.
    public static func redact(_ arguments: [String]) -> String? {
        guard !arguments.isEmpty, arguments.allSatisfy({ !$0.contains("\n") && !$0.contains("\r") && !$0.contains("\0") }) else { return nil }
        let hasCurl = arguments.contains { URL(fileURLWithPath: $0).lastPathComponent.lowercased() == "curl" }
        let credentialAliases: Set<String> = hasCurl ? ["-u", "--user", "-U", "--proxy-user"] : []
        let inlineCodeTools: Set<String> = ["node", "nodejs", "python", "python3", "ruby", "perl", "bun", "deno"]
        let shells: Set<String> = ["sh", "bash", "zsh", "fish", "dash", "csh", "tcsh"]
        for (index, argument) in arguments.enumerated() {
            let executable = URL(fileURLWithPath: argument).lastPathComponent.lowercased()
            let tail = arguments.dropFirst(index + 1)
            if (inlineCodeTools.contains(executable) || executable.hasPrefix("python3.")),
               tail.contains(where: { ["-c", "-e", "--eval", "--print"].contains($0) }) { return nil }
            if shells.contains(executable), tail.contains(where: { $0.hasPrefix("-") && !$0.hasPrefix("--") && $0.dropFirst().contains("c") }) { return nil }
        }
        var result: [String] = [], hideNext = false, headerNext = false
        for (index, arg) in arguments.enumerated() {
            if hideNext { result.append("[REDACTED]"); hideNext = false; continue }
            if headerNext {
                guard let value = sanitizeHeader(arg) else { return nil }
                result.append(value); headerNext = false; continue
            }
            if hasCurl, arg.hasPrefix("-H"), arg.count > 2 {
                guard let safe = sanitizeHeader(String(arg.dropFirst(2))) else { return nil }
                result.append("-H" + safe)
            } else if arg.hasPrefix("-"), let eq = arg.firstIndex(of: "=") {
                let key = String(arg[..<eq]), value = String(arg[arg.index(after: eq)...])
                if isSecret(key) || credentialAliases.contains(key) { result.append(key + "=[REDACTED]") }
                else if let safe = sanitizeValue(value) { result.append(key + "=" + safe) }
                else { return nil }
            } else if arg.hasPrefix("-"), isSecret(arg) || credentialAliases.contains(arg) {
                result.append(arg); hideNext = true
            } else if ["-H", "--header"].contains(arg) {
                result.append(arg); headerNext = true
            } else if index > 0, let eq = arg.firstIndex(of: "="), validEnvironmentName(String(arg[..<eq])) {
                result.append(String(arg[..<eq]) + "=[REDACTED]")
            } else if let safe = sanitizeValue(arg) { result.append(safe) }
            else { return nil }
        }
        guard !hideNext && !headerNext else { return nil }
        return result.map { token in token.contains(where: \.isWhitespace) ? "\"" + token.replacingOccurrences(of: "\"", with: "\\\"") + "\"" : token }.joined(separator: " ")
    }

    private static func validEnvironmentName(_ key: String) -> Bool {
        guard let first = key.first, first.isLetter || first == "_" else { return false }
        return key.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }
    private static func sanitizeHeader(_ value: String) -> String? {
        guard let colon = value.firstIndex(of: ":") else { return nil }
        if headerNames.contains(normalized(String(value[..<colon]))) { return String(value[...colon]) + " [REDACTED]" }
        return sanitizeValue(value, checkHeader: false)
    }
    private static func sanitizeValue(_ value: String, checkHeader: Bool = true) -> String? {
        if checkHeader, let colon = value.firstIndex(of: ":"), headerNames.contains(normalized(String(value[..<colon]))) {
            return String(value[...colon]) + " [REDACTED]"
        }
        guard value.contains("://") else { return value }
        guard var url = URLComponents(string: value), url.scheme != nil, url.host != nil else { return nil }
        url.user = nil; url.password = nil
        if url.fragment != nil { url.fragment = "[REDACTED]" }
        url.queryItems = url.queryItems?.map { item in isSecret(item.name) ? URLQueryItem(name: item.name, value: "[REDACTED]") : item }
        return url.string
    }
}
