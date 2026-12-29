//
//  VersionCompare.swift
//  Numeric-aware version comparison used for update detection.
//

import Foundation

enum VersionCompare {
    /// Returns true when `candidate` is newer than `current`.
    static func isNewer(_ candidate: String, than current: String) -> Bool {
        return compare(candidate, current) > 0
    }

    static func compare(_ lhs: String, _ rhs: String) -> Int {
        let left = tokenize(lhs)
        let right = tokenize(rhs)
        let count = max(left.count, right.count)
        for i in 0..<count {
            let a = i < left.count ? left[i] : Token.number(0)
            let b = i < right.count ? right[i] : Token.number(0)
            switch (a, b) {
            case (.number(let x), .number(let y)):
                if x != y { return x > y ? 1 : -1 }
            case (.text(let x), .text(let y)):
                if x != y { return x > y ? 1 : -1 }
            case (.number, .text):
                return 1
            case (.text, .number):
                return -1
            }
        }
        return 0
    }

    private enum Token: Equatable {
        case number(Int)
        case text(String)
    }

    private static func tokenize(_ version: String) -> [Token] {
        var text = version.trimmingCharacters(in: .whitespacesAndNewlines)
        // Treat "v1.2.3" and "1.2.3" as the same version.
        if let first = text.first, (first == "v" || first == "V"),
           let second = text.dropFirst().first, second.isNumber {
            text.removeFirst()
        }
        let separators = CharacterSet(charactersIn: ".-_+")
        let parts = text.components(separatedBy: separators)
        var tokens: [Token] = []
        for part in parts {
            let chunks = part.components(separatedBy: CharacterSet.alphanumerics.inverted)
            for chunk in chunks where !chunk.isEmpty {
                if let n = Int(chunk) {
                    tokens.append(.number(n))
                } else if chunk.lowercased().hasPrefix("v"),
                          let n = Int(chunk.dropFirst()) {
                    // "v1" segment produced by versions such as "1.0v2".
                    tokens.append(.number(n))
                } else {
                    tokens.append(.text(chunk.lowercased()))
                }
            }
        }
        return tokens
    }
}
