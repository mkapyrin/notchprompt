//
//  WordMatcher.swift
//  notchprompt
//
//  Aligns a live speech transcript against the script and tracks how far the
//  reader has progressed (0...1). Tuned for Russian: matching is diacritic-
//  and case-insensitive with a prefix fallback for inflected word forms.
//
//  This is an MVP heuristic — it advances monotonically and is meant to be
//  refined with on-device testing.
//

import Foundation

struct WordMatcher {
    /// Normalized script words (comments already stripped by the caller).
    let words: [String]

    /// Index of the next word we expect to hear.
    private(set) var cursor: Int = 0

    /// How many recognized words have already been folded into `cursor`.
    private(set) var consumedRecognizedCount: Int = 0

    /// How far ahead of the cursor we search for the next spoken word.
    private let lookahead: Int

    init(script: String, lookahead: Int = 14) {
        self.words = WordMatcher.tokenize(script)
        self.lookahead = max(1, lookahead)
    }

    var total: Int { words.count }

    var progress: Double {
        guard total > 0 else { return 0 }
        return min(1.0, Double(cursor) / Double(total))
    }

    /// Fold a full (cumulative) recognized transcript into the cursor. Only the
    /// words appended since the last call are processed, so repeated partial
    /// results don't over-advance.
    mutating func consume(fullRecognized recognized: [String]) {
        guard !words.isEmpty else { return }

        // A new recognition segment can reset/shrink the transcript; resync
        // rather than walking backwards.
        if recognized.count < consumedRecognizedCount {
            consumedRecognizedCount = recognized.count
            return
        }
        guard recognized.count > consumedRecognizedCount else { return }

        let fresh = recognized[consumedRecognizedCount...]
            .map(WordMatcher.normalize)
            .filter { !$0.isEmpty }
        consumedRecognizedCount = recognized.count

        for token in fresh {
            advance(with: token)
        }
    }

    /// Directly set progress (used by the no-speech fallback pacing).
    mutating func setCursor(toProgress progress: Double) {
        guard total > 0 else { return }
        let clamped = min(1.0, max(0.0, progress))
        cursor = min(total, Int((clamped * Double(total)).rounded()))
    }

    mutating func reset() {
        cursor = 0
        consumedRecognizedCount = 0
    }

    private mutating func advance(with token: String) {
        let end = min(words.count, cursor + lookahead)
        guard cursor < end else { return }
        for index in cursor..<end where WordMatcher.matches(words[index], token) {
            cursor = index + 1
            return
        }
    }

    // MARK: - Tokenization & matching

    static func tokenize(_ text: String) -> [String] {
        text
            .split { !$0.isLetter && !$0.isNumber }
            .map { normalize(String($0)) }
            .filter { !$0.isEmpty }
    }

    static func normalize(_ word: String) -> String {
        var result = ""
        for scalar in word.lowercased().folding(options: .diacriticInsensitive, locale: nil).unicodeScalars
        where CharacterSet.alphanumerics.contains(scalar) {
            result.unicodeScalars.append(scalar)
        }
        return result
    }

    static func matches(_ scriptWord: String, _ spoken: String) -> Bool {
        if scriptWord == spoken { return true }
        // Russian inflections: compare stems when both words are long enough.
        guard scriptWord.count >= 4, spoken.count >= 4 else { return false }
        let stem = min(scriptWord.count, spoken.count, 5)
        return scriptWord.prefix(stem) == spoken.prefix(stem)
    }
}
