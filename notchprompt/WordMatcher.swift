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
    /// Largest jump a single spoken word may cause. Anything farther needs a
    /// second consecutive word to confirm — this guards against a stray or
    /// misheard word matching a duplicate further down the script.
    private let maxSingleJump: Int
    /// A far match awaiting confirmation by the next consecutive word.
    private var pendingFarIndex: Int?

    init(script: String, lookahead: Int = 14, maxSingleJump: Int = 3) {
        self.words = WordMatcher.tokenize(script)
        self.lookahead = max(1, lookahead)
        self.maxSingleJump = max(0, maxSingleJump)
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
        pendingFarIndex = nil
    }

    mutating func reset() {
        cursor = 0
        consumedRecognizedCount = 0
        pendingFarIndex = nil
    }

    private mutating func advance(with token: String) {
        guard cursor < words.count else { return }

        // 1) Near zone: the nearest match within a bounded distance wins right
        //    away. Sequential reading and small stumbles stay here.
        let nearEnd = min(words.count, cursor + maxSingleJump + 1)
        for index in cursor..<nearEnd where WordMatcher.matches(words[index], token) {
            cursor = index + 1
            pendingFarIndex = nil
            return
        }

        // 2) Confirm a pending far candidate, but only if this word is the
        //    consecutive next one — two adjacent words must agree to jump far.
        if let pending = pendingFarIndex,
           pending + 1 < words.count,
           WordMatcher.matches(words[pending + 1], token) {
            cursor = pending + 2
            pendingFarIndex = nil
            return
        }

        // 3) Far zone: a single word may NOT jump here. Remember it as a
        //    candidate that the next consecutive word has to confirm.
        let farEnd = min(words.count, cursor + lookahead)
        if nearEnd < farEnd {
            for index in nearEnd..<farEnd where WordMatcher.matches(words[index], token) {
                pendingFarIndex = index
                return
            }
        }

        // 4) Nothing reachable matched — a gap breaks any pending confirmation.
        pendingFarIndex = nil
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
        // Stem match for Russian inflections, but tight enough that merely
        // similar words (работаю / работник) don't collapse together: both
        // words must be reasonably long, close in length, and share a 6-char
        // prefix.
        let scriptCount = scriptWord.count
        let spokenCount = spoken.count
        guard scriptCount >= 5, spokenCount >= 5, abs(scriptCount - spokenCount) <= 3 else {
            return false
        }
        let stem = min(scriptCount, spokenCount, 6)
        return scriptWord.prefix(stem) == spoken.prefix(stem)
    }
}
