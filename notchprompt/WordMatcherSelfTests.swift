//
//  WordMatcherSelfTests.swift
//  notchprompt
//
//  Debug-only checks for the speech→script alignment, focused on the
//  "same/similar word nearby" cases that could otherwise skip the cursor
//  several words ahead.
//

import Foundation

enum WordMatcherSelfTests {
    static func run() {
        assertSequentialDuplicatePicksNearest()
        assertStrayFarWordDoesNotJump()
        assertGenuineSkipConfirmedByTwoWords()
        assertSimilarWordsDoNotCollapse()
    }

    /// Reading straight through a script with repeated words lands on the
    /// nearest occurrence each time — never the later duplicate.
    private static func assertSequentialDuplicatePicksNearest() {
        var matcher = WordMatcher(script: "это очень важно это очень нужно")
        matcher.consume(fullRecognized: ["это", "очень", "важно", "это", "очень", "нужно"])
        assert(matcher.cursor == 6, "Sequential reading with duplicates should reach the end, got \(matcher.cursor)")
    }

    /// A single stray word that only matches a far-ahead duplicate must NOT
    /// move the cursor — it waits for confirmation that never comes.
    private static func assertStrayFarWordDoesNotJump() {
        var matcher = WordMatcher(script: "один браво виски танго ехо фокс адрес")
        // "один" advances to 1; the stray "адрес" matches only index 6 (far).
        matcher.consume(fullRecognized: ["один", "адрес"])
        assert(matcher.cursor == 1, "A stray far-only word must not jump the cursor, got \(matcher.cursor)")
    }

    /// A genuine skip is allowed once two consecutive spoken words confirm it.
    private static func assertGenuineSkipConfirmedByTwoWords() {
        var matcher = WordMatcher(script: "старт браво виски танго ехо финиш привет добрый")
        matcher.consume(fullRecognized: ["привет", "добрый"])
        assert(matcher.cursor == 8, "Two consecutive far words should confirm the jump, got \(matcher.cursor)")
    }

    /// Similar-but-different words don't match; inflections of the same word do.
    private static func assertSimilarWordsDoNotCollapse() {
        assert(WordMatcher.matches("работаю", "работник") == false, "работаю/работник must not match")
        assert(WordMatcher.matches("работаю", "работает") == true, "работаю/работает should match (same verb)")
        assert(WordMatcher.matches("привет", "привет") == true, "Identical words must match")
        assert(WordMatcher.matches("стол", "стола") == false, "Short words match only exactly")
    }
}
