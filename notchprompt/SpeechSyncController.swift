//
//  SpeechSyncController.swift
//  notchprompt
//
//  Listens to the microphone, recognizes speech on-device (Russian by
//  default), and reports reading progress (0...1) so the overlay can follow
//  the speaker. When recognition goes quiet it falls back to a gentle pace so
//  the scroll never freezes mid-read.
//

import AVFoundation
import Foundation
import Speech

@MainActor
final class SpeechSyncController {
    enum Status: Equatable {
        case idle
        case listening
        case unavailable(String)
    }

    private let recognizer: SFSpeechRecognizer?
    private let audioEngine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?

    private var matcher: WordMatcher?
    private var fallbackTimer: Timer?
    private var lastUpdateAt: Date?
    private var fallbackProgress: Double = 0

    private var isActive = false
    private var isRestarting = false
    private var currentScript: String = ""

    private let onProgress: (Double) -> Void
    private let onStatus: (Status) -> Void

    /// After this long with no recognition update, gently pace forward so the
    /// scroll doesn't freeze if the reader pauses or the mic drops a phrase.
    private let graceSeconds: TimeInterval = 2.5
    /// Fallback pace in words/second (~150 wpm).
    private let fallbackWordsPerSecond: Double = 2.5
    private let fallbackTickInterval: TimeInterval = 0.2

    init(
        locale: Locale = Locale(identifier: "ru-RU"),
        onProgress: @escaping (Double) -> Void,
        onStatus: @escaping (Status) -> Void
    ) {
        self.recognizer = SFSpeechRecognizer(locale: locale)
        self.onProgress = onProgress
        self.onStatus = onStatus
    }

    func start(script: String) {
        stop()
        currentScript = script

        guard let recognizer, recognizer.isAvailable else {
            onStatus(.unavailable("Распознавание речи недоступно для этого языка."))
            return
        }

        isActive = true
        requestAuthorization { [weak self] granted, message in
            guard let self, self.isActive else { return }
            guard granted else {
                self.isActive = false
                self.onStatus(.unavailable(message ?? "Доступ к микрофону или речи запрещён."))
                return
            }
            self.beginRecognition(recognizer: recognizer)
        }
    }

    func stop() {
        isActive = false
        teardownRecognition()
        matcher = nil
        lastUpdateAt = nil
        fallbackProgress = 0
        onStatus(.idle)
    }

    // MARK: - Authorization

    private func requestAuthorization(completion: @escaping (Bool, String?) -> Void) {
        SFSpeechRecognizer.requestAuthorization { speechStatus in
            let speechOK = speechStatus == .authorized
            AVCaptureDevice.requestAccess(for: .audio) { micOK in
                DispatchQueue.main.async {
                    if !speechOK {
                        completion(false, "Разрешение на распознавание речи отклонено.")
                    } else if !micOK {
                        completion(false, "Разрешение на доступ к микрофону отклонено.")
                    } else {
                        completion(true, nil)
                    }
                }
            }
        }
    }

    // MARK: - Recognition lifecycle

    private func beginRecognition(recognizer: SFSpeechRecognizer) {
        let matcher = WordMatcher(script: currentScript)
        guard matcher.total > 0 else {
            onStatus(.unavailable("Скрипт пуст — нечего синхронизировать."))
            isActive = false
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }

        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak request] buffer, _ in
            request?.append(buffer)
        }

        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            teardownRecognition()
            onStatus(.unavailable("Не удалось запустить микрофон."))
            isActive = false
            return
        }

        self.matcher = matcher
        self.request = request
        self.fallbackProgress = matcher.progress
        self.lastUpdateAt = Date()
        onStatus(.listening)
        startFallbackTimer()

        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self else { return }
            if let result {
                let words = result.bestTranscription.formattedString
                    .split { $0 == " " || $0.isNewline }
                    .map(String.init)
                Task { @MainActor in self.handleRecognized(words) }
            }
            if error != nil || (result?.isFinal ?? false) {
                Task { @MainActor in self.restartIfActive(recognizer: recognizer) }
            }
        }
    }

    private func restartIfActive(recognizer: SFSpeechRecognizer) {
        guard isActive, !isRestarting else { return }
        isRestarting = true
        teardownRecognition()
        // Small delay avoids a tight restart loop if recognition keeps failing.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self else { return }
            self.isRestarting = false
            guard self.isActive, recognizer.isAvailable else { return }
            self.beginRecognition(recognizer: recognizer)
        }
    }

    private func teardownRecognition() {
        fallbackTimer?.invalidate()
        fallbackTimer = nil
        task?.cancel()
        task = nil
        request?.endAudio()
        request = nil
        if audioEngine.isRunning {
            audioEngine.stop()
        }
        audioEngine.inputNode.removeTap(onBus: 0)
    }

    // MARK: - Progress

    private func handleRecognized(_ words: [String]) {
        guard isActive, var matcher else { return }
        matcher.consume(fullRecognized: words)
        self.matcher = matcher
        lastUpdateAt = Date()
        fallbackProgress = matcher.progress
        onProgress(matcher.progress)
    }

    private func startFallbackTimer() {
        fallbackTimer?.invalidate()
        fallbackTimer = Timer.scheduledTimer(withTimeInterval: fallbackTickInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tickFallback() }
        }
    }

    private func tickFallback() {
        guard isActive, var matcher, let last = lastUpdateAt, matcher.total > 0 else { return }
        guard Date().timeIntervalSince(last) > graceSeconds else { return }

        let perTick = fallbackWordsPerSecond * fallbackTickInterval / Double(matcher.total)
        fallbackProgress = min(1.0, fallbackProgress + perTick)
        matcher.setCursor(toProgress: fallbackProgress)
        self.matcher = matcher
        onProgress(fallbackProgress)
    }
}
