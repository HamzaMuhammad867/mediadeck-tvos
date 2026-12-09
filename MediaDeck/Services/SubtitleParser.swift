import Foundation

struct SubtitleCue {
    let start: Double
    let end: Double
    let text: String
}

/// Parses SRT and WebVTT into timed cues. Handles UTF-8, Windows-1256 (common for Arabic SRT) and Latin-1.
enum SubtitleParser {
    static func load(from url: URL) async throws -> [SubtitleCue] {
        let (data, _) = try await HTTPClient.shared.data(for: URLRequest(url: url, timeoutInterval: 20))
        let cues = parse(decode(data))
        if cues.isEmpty { throw HTTPError.decoding("No subtitle cues were found (expected SRT or WebVTT).") }
        return cues
    }

    static func decode(_ data: Data) -> String {
        if let text = String(data: data, encoding: .utf8) { return text }
        let arabic = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.windowsArabic.rawValue)))
        if let text = String(data: data, encoding: arabic) { return text }
        if let text = String(data: data, encoding: .isoLatin1) { return text }
        return String(decoding: data, as: UTF8.self)
    }

    static func parse(_ raw: String) -> [SubtitleCue] {
        let normalized = raw
            .replacingOccurrences(of: "\u{FEFF}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .joined(separator: "\n")

        var cues: [SubtitleCue] = []
        for block in normalized.components(separatedBy: "\n\n") {
            let lines = block.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            guard let timingIndex = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let parts = lines[timingIndex].components(separatedBy: "-->")
            guard parts.count == 2 else { continue }
            let endToken = parts[1].trimmingCharacters(in: .whitespaces)
                .components(separatedBy: " ").first ?? ""
            guard let start = seconds(parts[0]), let end = seconds(endToken), end > start else { continue }
            let body = lines[(timingIndex + 1)...].joined(separator: "\n")
            let clean = strip(body)
            if !clean.isEmpty { cues.append(SubtitleCue(start: start, end: end, text: clean)) }
        }
        return cues.sorted { $0.start < $1.start }
    }

    /// "01:02:03,456", "01:02:03.456" or "02:03.456".
    static func seconds(_ token: String) -> Double? {
        let value = token.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        let parts = value.split(separator: ":").map(String.init)
        guard parts.count == 2 || parts.count == 3 else { return nil }
        let numbers = parts.compactMap(Double.init)
        guard numbers.count == parts.count else { return nil }
        return numbers.count == 3
            ? numbers[0] * 3600 + numbers[1] * 60 + numbers[2]
            : numbers[0] * 60 + numbers[1]
    }

    static func strip(_ text: String) -> String {
        text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\\{[^}]*\\}", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Binary search for the cue showing at `time`.
    static func cue(at time: Double, in cues: [SubtitleCue]) -> SubtitleCue? {
        var low = 0, high = cues.count - 1, found = -1
        while low <= high {
            let mid = (low + high) / 2
            if cues[mid].start <= time { found = mid; low = mid + 1 } else { high = mid - 1 }
        }
        guard found >= 0 else { return nil }
        var index = found
        while index >= 0 && index > found - 3 {
            if cues[index].end >= time && cues[index].start <= time { return cues[index] }
            index -= 1
        }
        return nil
    }
}
