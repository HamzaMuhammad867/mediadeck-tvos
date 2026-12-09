import Foundation

/// Errors surfaced to the user with plain-language explanations.
enum HTTPError: LocalizedError {
    case status(Int, URL?)
    case timeout
    case offline
    case cannotReachHost
    case invalidURL
    case invalidResponse
    case decoding(String)
    case notFound(String)
    case message(String)

    init(_ error: URLError) {
        switch error.code {
        case .timedOut: self = .timeout
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff:
            self = .offline
        case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .secureConnectionFailed,
             .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid,
             .serverCertificateHasUnknownRoot:
            self = .cannotReachHost
        case .badURL, .unsupportedURL: self = .invalidURL
        default: self = .cannotReachHost
        }
    }

    var statusCode: Int? {
        if case .status(let code, _) = self { return code }
        return nil
    }

    /// Worth retrying automatically.
    var isTransient: Bool {
        switch self {
        case .status(let code, _): return code == 408 || code == 429 || (500...599).contains(code)
        case .timeout, .offline: return true
        default: return false
        }
    }

    var errorDescription: String? {
        switch self {
        case .status(let code, _): return HTTPError.message(forStatus: code)
        case .timeout: return "The server took too long to respond. Check the connection and try again."
        case .offline: return "The Apple TV appears to be offline, or the connection dropped."
        case .cannotReachHost: return "Couldn't reach the server. Check the address, that the server is running, and that it's reachable from the Apple TV's network."
        case .invalidURL: return "That address isn't a valid URL."
        case .invalidResponse: return "The server sent an unexpected response."
        case .decoding(let detail): return "The server's response couldn't be read. \(detail)"
        case .notFound(let what): return "\(what) wasn't found on the server."
        case .message(let text): return text
        }
    }

    static func message(forStatus code: Int) -> String {
        switch code {
        case 400: return "The server rejected the request (HTTP 400)."
        case 401: return "Sign-in required, or your session has expired (HTTP 401). Sign in again in the Servers tab."
        case 403: return "Access denied by the server (HTTP 403). The link may have expired, be region-locked, or only work on the website it came from."
        case 404: return "Not found (HTTP 404). The file or stream has moved or been removed."
        case 408: return "The server timed out waiting for the request (HTTP 408)."
        case 410: return "This content has been removed (HTTP 410)."
        case 429: return "Too many requests (HTTP 429). The server is rate-limiting; wait a moment and try again."
        case 500: return "The server hit an internal error (HTTP 500)."
        case 502, 504: return "The server's gateway failed (HTTP \(code)). Try again shortly."
        case 503: return "The service is temporarily unavailable (HTTP 503)."
        case 500...599: return "Server error (HTTP \(code))."
        default: return "The server answered with HTTP \(code)."
        }
    }
}

/// Shared networking with timeouts, retry/backoff for temporary failures and HTTP status mapping.
final class HTTPClient: @unchecked Sendable {
    static let shared = HTTPClient()
    let session: URLSession

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 90
        config.httpMaximumConnectionsPerHost = 6
        config.urlCache = URLCache.shared
        config.requestCachePolicy = .useProtocolCachePolicy
        session = URLSession(configuration: config)
    }

    func data(for request: URLRequest, retries: Int = 2) async throws -> (Data, HTTPURLResponse) {
        var attempt = 0
        while true {
            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else { throw HTTPError.invalidResponse }
                if (200..<300).contains(http.statusCode) { return (data, http) }
                let error = HTTPError.status(http.statusCode, request.url)
                if error.isTransient, attempt < retries {
                    attempt += 1
                    let wait = Self.delay(attempt: attempt, retryAfter: http.value(forHTTPHeaderField: "Retry-After"))
                    Diagnostics.log("HTTP \(http.statusCode) from \(Self.redact(request.url)); retry \(attempt)/\(retries) in \(String(format: "%.1f", wait))s", level: .warning)
                    try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                    continue
                }
                throw error
            } catch let urlError as URLError {
                if urlError.code == .cancelled { throw CancellationError() }
                let mapped = HTTPError(urlError)
                if mapped.isTransient, attempt < retries {
                    attempt += 1
                    let wait = Self.delay(attempt: attempt, retryAfter: nil)
                    Diagnostics.log("\(urlError.code.rawValue) for \(Self.redact(request.url)); retry \(attempt)/\(retries)", level: .warning)
                    try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                    continue
                }
                throw mapped
            }
        }
    }

    func json<T: Decodable>(_ request: URLRequest,
                            as type: T.Type = T.self,
                            decoder: JSONDecoder = JSONDecoder(),
                            retries: Int = 2) async throws -> T {
        let (data, _) = try await data(for: request, retries: retries)
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            Diagnostics.log("Decoding \(T.self) failed: \(error)", level: .error)
            throw HTTPError.decoding(String(String(describing: error).prefix(160)))
        }
    }

    /// Checks a media URL before handing it to AVPlayer, so HTTP errors get a precise message.
    /// HEAD first; if a server refuses HEAD (or signs URLs for GET only), fall back to a 2-byte ranged GET.
    func preflight(_ url: URL) async throws {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return }
        var head = URLRequest(url: url, timeoutInterval: 12)
        head.httpMethod = "HEAD"
        do {
            _ = try await data(for: head, retries: 2)
        } catch HTTPError.status(let code, _) where [400, 403, 405, 406, 501].contains(code) {
            var get = URLRequest(url: url, timeoutInterval: 12)
            get.setValue("bytes=0-1", forHTTPHeaderField: "Range")
            _ = try await data(for: get, retries: 2)
        }
    }

    static func delay(attempt: Int, retryAfter: String?) -> Double {
        if let retryAfter, let seconds = Double(retryAfter) { return min(max(seconds, 1), 10) }
        return min(pow(2.0, Double(attempt - 1)) * 0.8, 6)
    }

    /// Strips query strings (which can contain tokens) before logging.
    static func redact(_ url: URL?) -> String {
        guard let url, var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return "?" }
        comps.query = nil
        return comps.string ?? url.host ?? "?"
    }
}

/// Builds URLs on top of a base URL that may itself contain a path (e.g. https://host/jellyfin).
enum URLBuilder {
    static func make(base: URL, path: String, query: [String: String] = [:]) -> URL? {
        guard var comps = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        let basePath = comps.path.hasSuffix("/") ? String(comps.path.dropLast()) : comps.path
        comps.path = basePath + path
        if !query.isEmpty {
            comps.queryItems = query.keys.sorted().map { URLQueryItem(name: $0, value: query[$0]) }
        }
        return comps.url
    }

    /// Accepts "192.168.1.20:8096" or "https://media.example.com" and returns a usable base URL.
    static func normalizeServer(_ text: String, defaultScheme: String = "http") -> URL? {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if !value.lowercased().hasPrefix("http://") && !value.lowercased().hasPrefix("https://") {
            value = "\(defaultScheme)://\(value)"
        }
        while value.hasSuffix("/") { value.removeLast() }
        guard let url = URL(string: value), url.host != nil else { return nil }
        return url
    }
}

/// CodingKey that converts Jellyfin's PascalCase JSON keys to camelCase properties.
struct AnyCodingKey: CodingKey {
    var stringValue: String
    var intValue: Int?
    init(_ string: String) { stringValue = string; intValue = nil }
    init?(stringValue: String) { self.stringValue = stringValue; intValue = nil }
    init?(intValue: Int) { stringValue = String(intValue); self.intValue = intValue }
}

extension JSONDecoder {
    static var pascalCase: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .custom { keys in
            let key = keys.last?.stringValue ?? ""
            guard let first = key.first else { return AnyCodingKey(key) }
            return AnyCodingKey(first.lowercased() + key.dropFirst())
        }
        return decoder
    }
}

enum AppInfo {
    static var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }
    static var build: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
    }
}

enum DeviceIdentity {
    private static let key = "mediadeck.deviceID"
    static var id: String {
        if let existing = UserDefaults.standard.string(forKey: key) { return existing }
        let fresh = UUID().uuidString
        UserDefaults.standard.set(fresh, forKey: key)
        return fresh
    }
}
