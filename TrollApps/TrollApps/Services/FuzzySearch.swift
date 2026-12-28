//
//  FuzzySearch.swift
//  TrollApps
//
//  Lightweight, zero-dependency fuzzy matcher with relevance scoring.
//  Supports multi-token queries, prefix / substring / subsequence matching,
//  and bounded edit-distance typo tolerance (both Latin and CJK text).
//

import Foundation

enum FuzzySearch {

    /// Tokenizes a query into lowercase, diacritic-folded words.
    static func tokenize(_ query: String) -> [String] {
        let folded = fold(query)
        return folded.components(separatedBy: CharacterSet.whitespacesAndNewlines)
            .filter { !$0.isEmpty }
    }

    /// Scores a single token against a single field. `nil` means no match;
    /// larger scores indicate stronger relevance.
    static func score(query token: String, against field: String?) -> Int? {
        let q = fold(token)
        let c = fold(field ?? "")
        guard !q.isEmpty, !c.isEmpty else { return nil }
        if c == q { return 1200 }
        if c.hasPrefix(q) { return 1000 - min(c.count - q.count, 120) }
        if let range = c.range(of: q) {
            let offset = c.distance(from: c.startIndex, to: range.lowerBound)
            return 800 - min(offset, 120)
        }
        if let subseq = subsequenceScore(q, c) { return subseq }
        // Typo tolerance across words (e.g. "trolapps" -> "TrollApps").
        let maxDistance = max(1, min(3, q.count / 3))
        var best = 0
        for word in c.components(separatedBy: CharacterSet.alphanumerics.inverted) where !word.isEmpty {
            guard let d = editDistance(q, word, maxDistance: maxDistance) else { continue }
            let candidate = 520 - d * 70 - min(abs(word.count - q.count), 10) * 6
            best = max(best, candidate)
        }
        return best > 0 ? best : nil
    }

    /// Ranks items by fuzzy relevance. Original order breaks ties so an
    /// already alphabetically sorted catalogue stays predictable.
    static func rank<T>(_ items: [T],
                        query: String,
                        fields: (T) -> [(String?, Int)]) -> [T] {
        let tokens = tokenize(query)
        guard !tokens.isEmpty else { return items }
        let scored: [(Int, T, Int)] = items.enumerated().compactMap { offset, item in
            let candidates = fields(item)
            var total = 0
            for token in tokens {
                var best = 0
                for (text, weight) in candidates {
                    if let s = score(query: token, against: text) {
                        best = max(best, s + weight)
                    }
                }
                guard best > 0 else { return nil }
                total += best
            }
            return (offset, item, total)
        }
        return scored.sorted { lhs, rhs in
            if lhs.2 != rhs.2 { return lhs.2 > rhs.2 }
            return lhs.0 < rhs.0
        }.map(\.1)
    }

    static func rankApps(_ apps: [RepoApp], query: String) -> [RepoApp] {
        rank(apps, query: query) { app in
            [
                (app.name, 220),
                (app.bundleIdentifier, 110),
                (app.developerName, 70),
                (app.subtitle, 45),
                (app.version, 25),
                (app.localizedDescription, 10)
            ]
        }
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Ordered subsequence match with bounded gaps, e.g. "ta" -> "TrollApps".
    private static func subsequenceScore(_ q: String, _ c: String) -> Int? {
        let needle = Array(q)
        let haystack = Array(c)
        guard needle.count >= 2, needle.count <= haystack.count else { return nil }
        var qi = 0
        var first = -1
        for (ci, ch) in haystack.enumerated() where ch == needle[qi] {
            if first < 0 { first = ci }
            qi += 1
            if qi == needle.count {
                let gaps = (ci - first + 1) - needle.count
                guard gaps <= needle.count * 2 + 2 else { return nil }
                return 480 - gaps * 14 - min(first, 60)
            }
        }
        return nil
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
        return previous[y.count]
    }
}
