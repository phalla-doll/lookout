import Foundation

public enum CommandRedactor {
    private static let secretNames: Set<String> = ["token", "accesstoken", "refreshtoken", "authtoken", "apikey", "secret", "clientsecret", "password", "passwd"]
    private static let headerNames: Set<String> = ["authorization", "proxyauthorization", "xapikey", "cookie"]
    private static let inlineCodeTools: Set<String> = ["node", "nodejs", "python", "python3", "ruby", "perl", "bun", "deno"]
    private static let shells: Set<String> = ["sh", "bash", "zsh", "fish", "dash", "csh", "tcsh"]
    private static let inlineFlags: Set<String> = ["-c", "-e", "--eval", "--print"]
    private static let curlCredentials: Set<String> = ["-u", "--user", "-U", "--proxy-user"]
    private static func normalized(_ name: String) -> String { name.lowercased().filter(\.isLetter) }
    private static func isSecret(_ name: String) -> Bool { secretNames.contains(normalized(name)) }

    /// Receives structured argv only. Unknown shell programs are deliberately unavailable.
    public static func redact(_ arguments: [String]) -> String? {
        guard !arguments.isEmpty, arguments.allSatisfy({ !$0.contains("\n") && !$0.contains("\r") && !$0.contains("\0") }) else { return nil }
        // Scan suffix flags once, rather than rescanning the remaining argv for every tool.
        // Basename checks are lexical; constructing file URLs here also resolves relative paths.
        var hasCurl = false, hasInlineFlag = false, hasShellFlag = false
        for argument in arguments.reversed() {
            let executable = (argument as NSString).lastPathComponent.lowercased()
            if (inlineCodeTools.contains(executable) || executable.hasPrefix("python3.")) && hasInlineFlag { return nil }
            if shells.contains(executable) && hasShellFlag { return nil }
            hasCurl = hasCurl || executable == "curl"
            hasInlineFlag = hasInlineFlag || inlineFlags.contains(argument)
            hasShellFlag = hasShellFlag || (argument.hasPrefix("-") && !argument.hasPrefix("--") && argument.dropFirst().contains("c"))
        }
        let credentialAliases: Set<String> = hasCurl ? curlCredentials : []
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
