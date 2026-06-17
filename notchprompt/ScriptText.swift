//
//  ScriptText.swift
//  notchprompt
//
//  Helpers for teleprompter script text: bracketed [comments] are shown
//  dimmed/italic on the overlay and excluded from word/time calculations.
//

import SwiftUI

enum ScriptText {
    /// Matches a single-level bracketed comment, e.g. `[breathe]` or a
    /// multi-line `[note ...]`. Nested brackets are not supported by design.
    private static let commentPattern = try! NSRegularExpression(pattern: "\\[[^\\]]*\\]")

    /// Ranges of bracketed comments within `text`.
    static func commentRanges(in text: String) -> [Range<String.Index>] {
        guard !text.isEmpty else { return [] }
        let fullRange = NSRange(text.startIndex..<text.endIndex, in: text)
        return commentPattern
            .matches(in: text, range: fullRange)
            .compactMap { Range($0.range, in: text) }
    }

    /// The script rendered for the overlay: comments dimmed and italicised so
    /// they read as cues, not lines to speak.
    static func attributedScript(_ text: String, fontSize: CGFloat) -> AttributedString {
        var attributed = AttributedString(text)
        attributed.font = .system(size: fontSize, weight: .regular, design: .monospaced)
        attributed.foregroundColor = .white

        for range in commentRanges(in: text) {
            guard
                let lower = AttributedString.Index(range.lowerBound, within: attributed),
                let upper = AttributedString.Index(range.upperBound, within: attributed)
            else { continue }

            let attributedRange = lower..<upper
            attributed[attributedRange].foregroundColor = .white.opacity(0.45)
            attributed[attributedRange].font = .system(size: fontSize, weight: .regular, design: .monospaced).italic()
        }

        return attributed
    }

    /// The script with bracketed comments removed, used for read-time
    /// estimation and (later) voice matching so cues don't skew the pace.
    static func strippedForCounting(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        let mutable = NSMutableString(string: text)
        let fullRange = NSRange(location: 0, length: mutable.length)
        commentPattern.replaceMatches(in: mutable, range: fullRange, withTemplate: " ")
        return mutable as String
    }
}
