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
//  Performance: `SearchIndex` pre-normalizes every app's searchable fields
//  once per catalogue change, so each keystroke only scores query tokens
//  instead of folding/diacritic-stripping/word-splitting the whole catalogue.
//

import Foundation

enum FuzzySearch {

    private struct Field {
        let text: String            // normalized full field
        let words: [String]         // normalized words (camelCase split, CJK kept whole)
        let initials: [Character]   // first character of every word
        let latinWords: [String]    // typo-tolerance candidates (Latin only)
        let weight: Int
    }

    private struct Entry {
        let app: RepoApp
        let name: String            // normalized name
        let nameLength: Int
        let fields: [Field]
    }

    /// Pre-built catalogue index. Create once per catalogue change and reuse
    /// across keystrokes; ranking never mutates the index.
    struct SearchIndex {
        private let entries: [Entry]

        init(apps: [RepoApp]) {
            var built: [Entry] = []
            built.reserveCapacity(apps.count)
            for app in apps {
                let rawFields: [(String?, Int)] = [
                    (app.name, 300),
                    (app.bundleIdentifier, 160),
                    (app.developerName, 110),
                    (app.subtitle, 60)
                ]
                let fields: [Field] = rawFields.compactMap { pair -> Field? in
                    guard let text = pair.0 else { return nil }
                    let normalized = FuzzySearch.normalize(text)
                    guard !normalized.isEmpty else { return nil }
                    let words = FuzzySearch.splitWords(text)
                    var latinCandidates = words.filter { FuzzySearch.isLatin($0) }
                    if words.count > 1 {
                        let joined = words.joined()
                        if FuzzySearch.isLatin(joined) { latinCandidates.append(joined) }
                    }
                    return Field(text: normalized,
                                 words: words,
                                 initials: words.compactMap { $0.first },
                                 latinWords: latinCandidates,
                                 weight: pair.1)
                }
                guard !fields.isEmpty else { continue }
                built.append(Entry(app: app,
                                   name: FuzzySearch.normalize(app.name),
                                   nameLength: app.name.count,
                                   fields: fields))
            }
            entries = built
        }

        /// Number of indexed apps (apps with no searchable field are skipped).
        var count: Int { entries.count }

        func rank(query: String) -> [RepoApp] {
            let tokens = FuzzySearch.tokenize(query)
            guard !tokens.isEmpty else { return entries.map(\.app) }
            let phrase = FuzzySearch.normalize(query)

            var scored: [(score: Int, index: Int, app: RepoApp)] = []
            scored.reserveCapacity(entries.count)
            for (index, entry) in entries.enumerated() {
                var total = 0
                var matchedAll = true
                for token in tokens {
                    var best = 0
                    for field in entry.fields {
                        if let quality = FuzzySearch.match(token: token, field: field) {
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
                    if entry.name == phrase {
                        total += 900
                    } else if entry.name.hasPrefix(phrase) {
                        total += 600
                    } else if entry.name.contains(phrase) {
                        total += 400
                    }
                }
                // Prefer shorter names when scores are otherwise close.
                total -= min(entry.nameLength, 60) / 4
                scored.append((total, index, entry.app))
            }

            return scored.sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                let order = lhs.app.name.localizedCaseInsensitiveCompare(rhs.app.name)
                if order != .orderedSame { return order == .orderedAscending }
                return lhs.index < rhs.index
            }.map(\.app)
        }
    }

    /// Convenience for one-off queries. Prefer a cached `SearchIndex` in hot paths.
    static func rankApps(_ apps: [RepoApp], query: String) -> [RepoApp] {
        SearchIndex(apps: apps).rank(query: query)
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
        if token.count >= 2, field.initials.count >= 2, field.words.count >= 2 {
            let initials = String(field.initials)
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
        guard token.count >= 4, isLatin(token), !field.latinWords.isEmpty else { return nil }
        let maxDistance = token.count >= 7 ? 2 : 1
        var best = 0
        for candidate in field.latinWords {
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
