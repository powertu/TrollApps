//
//  FuzzySearch.swift
//  TrollApps
//
//  Case-insensitive relevance search for app catalogues.
//
//  Matching is deliberately strict so unrelated apps never show up:
//    1. exact / prefix / word-prefix / substring matches on name, bundle id,
//       developer and subtitle (the long description is never searched);
//    2. word-initials abbreviations (e.g. "vsc" -> "Visual Studio Code");
//    3. bounded typo tolerance for Latin tokens of 4+ characters only.
//  Every query token must match at least one field. Ranking prefers name
//  matches, shorter/earlier matches, whole-phrase hits and alphabetical order.
//

import Foundation

enum FuzzySearch {

    private struct Field {
        let text: String       // normalized full field
        let words: [String]    // normalized words (camelCase split, CJK kept whole)
        let weight: Int
    }

    static func rankApps(_ apps: [RepoApp], query: String) -> [RepoApp] {
        let tokens = tokenize(query)
        guard !tokens.isEmpty else { return apps }
        let phrase = normalize(query)

        var scored: [(score: Int, index: Int, app: RepoApp)] = []
        scored.reserveCapacity(apps.count)
        for (index, app) in apps.enumerated() {
            let rawFields: [(String?, Int)] = [
                (app.name, 300),
                (app.bundleIdentifier, 160),
                (app.developerName, 110),
                (app.subtitle, 60)
            ]
            let fields: [Field] = rawFields.compactMap { pair -> Field? in
                guard let text = pair.0 else { return nil }
                let normalized = normalize(text)
                guard !normalized.isEmpty else { return nil }
                return Field(text: normalized, words: splitWords(text), weight: pair.1)
            }
            guard !fields.isEmpty else { continue }

            var total = 0
            var matchedAll = true
            for token in tokens {
                var best = 0
                for field in fields {
                    if let quality = match(token: token, field: field) {
                        // Field weight is added per matched token so name hits
                        // always outrank bundle id / developer / subtitle hits.
                        best = max(best, quality + field.weight)
                    }
                }
                guard best > 0 else {
                    matchedAll = false
                    break
                }
                total += best
            }
            guard matchedAll else { continue }

            // Whole-phrase bonus: "qq music" matching the name contiguously beats
            // the same tokens scattered across different fields.
            if tokens.count > 1 {
                let name = normalize(app.name)
                if name == phrase {
                    total += 900
                } else if name.hasPrefix(phrase) {
                    total += 600
                } else if name.contains(phrase) {
                    total += 400
                }
            }
            // Prefer shorter names when scores are otherwise close.
            total -= min(app.name.count, 60) / 4
            scored.append((total, index, app))
        }

        return scored.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            let order = lhs.app.name.localizedCaseInsensitiveCompare(rhs.app.name)
            if order != .orderedSame { return order == .orderedAscending }
            return lhs.index < rhs.index
        }.map(\.app)
    }

    // MARK: - Normalization

    /// Lowercases, folds width/diacritics and trims. All matching is case-insensitive.
    static func normalize(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .widthInsensitive, .caseInsensitive], locale: nil)
            .lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func tokenize(_ query: String) -> [String] {
        normalize(query)
            .components(separatedBy: CharacterSet.whitespacesAndNewlines)
            .filter { !$0.isEmpty }
    }

    /// Splits a raw field into normalized words. Non-alphanumerics and
    /// lower -> upper transitions (camelCase) start a new word; CJK runs stay
    /// together and are matched by substring.
    private static func splitWords(_ raw: String) -> [String] {
        var result: [String] = []
        var current = ""
        var previousWasLower = false
        func flush() {
            let word = normalize(current)
            if !word.isEmpty { result.append(word) }
            current = ""
        }
        for ch in raw {
            if ch.isLetter || ch.isNumber {
                if ch.isUppercase && previousWasLower && !current.isEmpty {
                    flush()
                }
                current.append(ch)
                previousWasLower = ch.isLowercase
            } else {
                flush()
                previousWasLower = false
            }
        }
        flush()
        return result
    }

    // MARK: - Single token matching

    private static func match(token: String, field: Field) -> Int? {
        let c = field.text
        guard !c.isEmpty else { return nil }
        if c == token { return 1000 }
        if c.hasPrefix(token) {
            return 900 - min(c.count - token.count, 60) / 3
        }
        // Word-boundary prefix ("swift" -> "swiftgram" or "app.swiftgram.ios").
        var bestWord = 0
        for word in field.words {
            if word == token {
                bestWord = max(bestWord, 860)
            } else if word.hasPrefix(token) {
                bestWord = max(bestWord, 820 - min(word.count - token.count, 40) / 2)
            }
        }
        if bestWord > 0 { return bestWord }
        // Contiguous substring anywhere ("gram" -> "swiftgram", "音乐" -> "QQ音乐").
        if let range = c.range(of: token) {
            let offset = c.distance(from: c.startIndex, to: range.lowerBound)
            return 700 - min(offset, 60) / 2
        }
        // Word-initials abbreviation for multi-word fields, 2+ characters.
        if token.count >= 2, field.words.count >= 2 {
            let initials = String(field.words.compactMap { $0.first })
            if initials == token { return 620 }
            if initials.hasPrefix(token) {
                return 560 - min(initials.count - token.count, 20) * 4
            }
        }
        // Bounded typo tolerance: Latin tokens of 4+ characters only.
        if let typo = typoScore(token: token, field: field) { return typo }
        return nil
    }

    private static func typoScore(token: String, field: Field) -> Int? {
        guard token.count >= 4, isLatin(token) else { return nil }
        let maxDistance = token.count >= 7 ? 2 : 1
        var candidates = field.words.filter { isLatin($0) }
        if field.words.count > 1 {
            let joined = field.words.joined()
            if isLatin(joined) { candidates.append(joined) }
        }
        var best = 0
        for candidate in candidates {
            guard abs(candidate.count - token.count) <= maxDistance else { continue }
            guard let d = editDistance(token, candidate, maxDistance: maxDistance) else { continue }
            let score = 520 - d * 70 - min(abs(candidate.count - token.count), 6) * 8
            best = max(best, score)
        }
        return best > 0 ? best : nil
    }

    private static func isLatin(_ text: String) -> Bool {
        !text.isEmpty && text.unicodeScalars.allSatisfy { $0.value < 128 && (CharacterSet.alphanumerics.contains($0)) }
    }

    /// Bounded Levenshtein distance; returns nil as soon as the limit is exceeded.
    private static func editDistance(_ a: String, _ b: String, maxDistance: Int) -> Int? {
        let x = Array(a)
        let y = Array(b)
        guard abs(x.count - y.count) <= maxDistance else { return nil }
        var previous = Array(0...y.count)
        var current = Array(repeating: 0, count: y.count + 1)
        for i in 1...x.count {
            current[0] = i
            var rowMin = current[0]
            for j in 1...y.count {
                let cost = x[i - 1] == y[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
                rowMin = min(rowMin, current[j])
            }
            if rowMin > maxDistance { return nil }
            swap(&previous, &current)
        }
        // The row minimum can stay within the bound while the final distance
        // still exceeds it (e.g. "reza" vs "realm"); reject those matches.
        let distance = previous[y.count]
        return distance <= maxDistance ? distance : nil
    }
}
