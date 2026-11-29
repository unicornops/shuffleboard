import Foundation

// MARK: - ServerAddress

/// The server address typed on the sign-in screen, made into the HTTPS URL to sign in to (#215).
///
/// It accepts what people type or paste: a bare host (`cloud.example`), a host with a port or a sub-folder
/// (`cloud.example:8443/nextcloud`), and full URLs, including a page copied from the browser
/// (`https://cloud.example/apps/deck/board/3`), whose path is cut where the server's own pages begin. Shuffleboard
/// only connects over HTTPS, so `http://` becomes `https://` (and `upgradedFromHTTP` says so).
///
/// The parsing is done here rather than by `URL`/`URLComponents`, whose handling of unusual input (spaces, hosts in
/// other scripts, a bare `https://`) differs between macOS versions and platforms. Only the finished, ASCII-only
/// address is handed to `URL`.
struct ServerAddress: Equatable, Sendable {
    /// Where the server is, e.g. `https://cloud.example:8443/nextcloud`, with no trailing slash.
    let url: URL
    /// The host and port to name in messages, e.g. `cloud.example:8443`, as typed (not in punycode).
    let server: String
    /// The host, port and sub-folder to show, e.g. `cloud.example:8443/nextcloud`.
    let displayName: String
    /// The address began with `http://`, which was changed to `https://`.
    let upgradedFromHTTP: Bool

    /// Path segments where a server's own pages begin: anything from here on was copied from the browser.
    private static let serverPages: Set = [
        "index.php", "remote.php", "public.php", "status.php", "apps", "login", "ocs",
    ]

    /// Reads `input` as a server address, or says why it can't be one.
    static func parse(_ input: String) -> Result<Self, ServerAddressError> {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(.empty) }
        guard !trimmed.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.contains($0) }) else {
            return .failure(.containsSpaces)
        }
        guard !trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            return .failure(.invalidHost)
        }

        var rest = Substring(trimmed)
        var upgraded = false
        if let separator = rest.range(of: "://") {
            switch rest[..<separator.lowerBound].lowercased() {
            case "https": break
            case "http": upgraded = true
            default: return .failure(.unsupportedScheme)
            }
            rest = rest[separator.upperBound...]
        }

        // The authority ends at the first of "/", "?" or "#"; a user name and password can only be in it.
        let authorityEnd = rest.firstIndex { "/?#".contains($0) } ?? rest.endIndex
        let authority = rest[..<authorityEnd]
        guard !authority.contains("@") else { return .failure(.credentials) }
        let afterAuthority = rest[authorityEnd...]
        let path = afterAuthority.prefix { $0 != "?" && $0 != "#" }

        return hostAndPort(authority).flatMap { found in
            build(host: found.0, port: found.1, path: path, upgraded: upgraded)
        }
    }

    /// Splits `authority` into a host (IPv6 literals without their brackets) and an optional port.
    private static func hostAndPort(_ authority: Substring) -> Result<(Host, Int?), ServerAddressError> {
        let hostPart: Substring
        let portPart: Substring?
        if authority.hasPrefix("[") {
            guard let close = authority.firstIndex(of: "]") else { return .failure(.invalidHost) }
            hostPart = authority[authority.index(after: authority.startIndex) ..< close]
            let after = authority[authority.index(after: close)...]
            guard after.isEmpty || after.hasPrefix(":") else { return .failure(.invalidHost) }
            portPart = after.isEmpty ? nil : after.dropFirst()
            guard let host = Host(ipv6: hostPart) else { return .failure(.invalidHost) }
            return port(portPart).map { (host, $0) }
        }
        let colons = authority.filter { $0 == ":" }.count
        guard colons <= 1 else { return .failure(.invalidHost) }
        if let colon = authority.firstIndex(of: ":") {
            hostPart = authority[..<colon]
            portPart = authority[authority.index(after: colon)...]
        } else {
            hostPart = authority
            portPart = nil
        }
        guard !hostPart.isEmpty else { return .failure(.missingHost) }
        guard let host = Host(name: hostPart) else { return .failure(.invalidHost) }
        return port(portPart).map { (host, $0) }
    }

    /// The port in `text`; nil for none, or for the HTTPS default. A colon with nothing after it is ignored.
    private static func port(_ text: Substring?) -> Result<Int?, ServerAddressError> {
        guard let text, !text.isEmpty else { return .success(nil) }
        guard text.allSatisfy({ ("0" ... "9").contains($0) }), text.count <= 5, let port = Int(text),
              (1 ... 65535).contains(port) else { return .failure(.invalidPort) }
        return .success(port == 443 ? nil : port)
    }

    private static func build(
        host: Host,
        port: Int?,
        path: Substring,
        upgraded: Bool
    )
        -> Result<Self, ServerAddressError> {
        var segments: [String] = []
        for raw in path.split(separator: "/") {
            let segment = raw.removingPercentEncoding ?? String(raw)
            if serverPages.contains(segment.lowercased()) {
                break
            }
            switch segment {
            case ".": continue
            case "..": _ = segments.popLast()
            default: segments.append(segment)
            }
        }
        var pathAllowed = CharacterSet.urlPathAllowed
        pathAllowed.remove("/")
        let encodedPath = segments.map { "/" + ($0.addingPercentEncoding(withAllowedCharacters: pathAllowed) ?? $0) }
            .joined()
        let portSuffix = port.map { ":\($0)" } ?? ""
        guard let url = URL(string: "https://\(host.ascii)\(portSuffix)\(encodedPath)") else {
            return .failure(.invalidHost)
        }
        let server = host.display + portSuffix
        let shownPath = segments.map { "/" + $0 }.joined()
        return .success(Self(
            url: url,
            server: server,
            displayName: server + shownPath,
            upgradedFromHTTP: upgraded
        ))
    }
}

// MARK: - Host

extension ServerAddress {
    /// A checked host name or IP address, in the ASCII form for the URL and the form to show.
    private struct Host {
        /// For the URL: punycode for names in other scripts, brackets around IPv6 addresses.
        let ascii: String
        /// For messages: as typed, in lower case.
        let display: String

        /// A host name or IPv4 address: lower-cased, without a trailing dot, each label in other scripts in
        /// punycode (IDNA), with letters, digits, "-" and "_" only.
        init?(name: Substring) {
            // The full stops of Chinese and Japanese text separate labels too (UTS #46).
            let unified = String(name).precomposedStringWithCanonicalMapping.lowercased()
                .replacingOccurrences(of: "\u{3002}", with: ".")
                .replacingOccurrences(of: "\u{FF0E}", with: ".")
                .replacingOccurrences(of: "\u{FF61}", with: ".")
            let display = unified.hasSuffix(".") ? String(unified.dropLast()) : unified
            let labels = display.split(separator: ".", omittingEmptySubsequences: false)
            guard !display.isEmpty, !labels.contains(where: \.isEmpty) else { return nil }
            var encoded: [String] = []
            for label in labels {
                guard let ascii = Self.asciiLabel(label), ascii.count <= 63 else { return nil }
                encoded.append(ascii)
            }
            let ascii = encoded.joined(separator: ".")
            guard ascii.count <= 253 else { return nil }
            self.ascii = ascii
            self.display = display
        }

        /// An IPv6 address, written without its brackets: hex digits, ":" and "." (for an embedded IPv4 address).
        init?(ipv6: Substring) {
            let address = ipv6.lowercased()
            let allowed = Set("0123456789abcdef:.")
            guard address.contains(":"), address.allSatisfy(allowed.contains) else { return nil }
            self.ascii = "[\(address)]"
            self.display = ascii
        }

        private static func asciiLabel(_ label: Substring) -> String? {
            if label.unicodeScalars.allSatisfy(\.isASCII) {
                let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789-_")
                return label.allSatisfy(allowed.contains) ? String(label) : nil
            }
            // A name in another script: letters, marks and digits only, so punctuation that looks like "/" or ":"
            // can't hide in it.
            let scalars = Array(label.unicodeScalars)
            for scalar in scalars where !scalar.isASCII {
                guard CharacterSet.alphanumerics.contains(scalar) else { return nil }
            }
            for scalar in scalars where scalar.isASCII {
                guard "abcdefghijklmnopqrstuvwxyz0123456789-".unicodeScalars.contains(scalar) else { return nil }
            }
            return Punycode.encode(scalars).map { "xn--" + $0 }
        }
    }
}

// MARK: - ServerAddressError

/// Why a server address can't be used (#215).
enum ServerAddressError: Error, Equatable, Sendable {
    case empty
    /// A scheme was given, but no host: `https://`.
    case missingHost
    case containsSpaces
    /// `user:password@cloud.example`.
    case credentials
    /// A scheme other than `https` or `http`, such as `ftp://`.
    case unsupportedScheme
    case invalidPort
    case invalidHost

    /// What to tell the user, or nil while the address is still being typed (empty, or `https://` so far).
    var hint: String? {
        switch self {
        case .empty, .missingHost:
            nil

        case .containsSpaces:
            String(localized: "A server address can't contain spaces.")

        case .credentials:
            String(localized: "Leave your user name and password out of the address. You sign in in the browser.")

        case .unsupportedScheme:
            String(localized: """
            Shuffleboard connects over HTTPS. Use an address that starts with https://, or just the server's name.
            """)

        case .invalidPort:
            String(localized: "The port after the colon isn't a valid number. Use one between 1 and 65535.")

        case .invalidHost:
            String(localized: "That isn't a valid server name. Check the address, for example cloud.example.com.")
        }
    }
}

// MARK: - Punycode

/// RFC 3492 Punycode, which turns a host name label in another script into ASCII ("bücher" into "bcher-kva").
enum Punycode {
    private static let base = 36
    private static let tMin = 1
    private static let tMax = 26
    private static let skew = 38
    private static let damp = 700

    /// The label's Punycode, without the "xn--" prefix; nil if it's too long to encode.
    static func encode(_ scalars: [Unicode.Scalar]) -> String? {
        let codes = scalars.map { Int($0.value) }
        var output = scalars.filter(\.isASCII).map(Character.init)
        let basicCount = output.count
        if basicCount > 0 {
            output.append("-")
        }
        var code = 128
        var delta = 0
        var bias = 72
        var handled = basicCount
        while handled < codes.count {
            guard let next = codes.filter({ $0 >= code }).min() else { return nil }
            let (step, overflow) = (next - code).multipliedReportingOverflow(by: handled + 1)
            guard !overflow, delta <= Int(Int32.max) - step else { return nil }
            delta += step
            code = next
            for value in codes {
                if value < code {
                    delta += 1
                }
                guard value == code else { continue }
                output += digits(for: delta, bias: bias)
                bias = adapt(delta, points: handled + 1, first: handled == basicCount)
                delta = 0
                handled += 1
            }
            delta += 1
            code += 1
        }
        return String(output)
    }

    /// `delta` as a generalised variable-length integer.
    private static func digits(for delta: Int, bias: Int) -> [Character] {
        var result: [Character] = []
        var remainder = delta
        var position = base
        while true {
            let threshold = position <= bias ? tMin : (position >= bias + tMax ? tMax : position - bias)
            if remainder < threshold {
                break
            }
            result.append(digit(threshold + (remainder - threshold) % (base - threshold)))
            remainder = (remainder - threshold) / (base - threshold)
            position += base
        }
        result.append(digit(remainder))
        return result
    }

    private static func adapt(_ delta: Int, points: Int, first: Bool) -> Int {
        var delta = first ? delta / damp : delta / 2
        delta += delta / points
        var position = 0
        while delta > ((base - tMin) * tMax) / 2 {
            delta /= base - tMin
            position += base
        }
        return position + (base - tMin + 1) * delta / (delta + skew)
    }

    private static func digit(_ value: Int) -> Character {
        let scalar = value < 26 ? 97 + value : 22 + value // "a"…"z", then "0"…"9"
        return Character(Unicode.Scalar(UInt8(scalar)))
    }
}
