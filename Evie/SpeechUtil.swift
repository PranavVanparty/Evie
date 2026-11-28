//
//  Speech.swift
//  Evie
//
//  Created by Pranav Vanparty on 11/27/26.
//

import Foundation
import AVFoundation
import Speech

final class SpeechUtil {
    private var transcriber: SpeechTranscriber?
    private var analyzer:SpeechAnalyzer?
    private var resultsTask: Task<String, Error>? // The collector of Transcribed words
    private let engine = AVAudioEngine()
    private var inputContinuation: AsyncStream<AnalyzerInput>.Continuation?
    
    var onPartialText: ((String) -> Void)? // optional: live text for the UI
    
    func listenAndAnalyze() async throws {
        let transcriber = SpeechTranscriber(locale: .current, preset: .transcription)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        self.transcriber = transcriber
        self.analyzer = analyzer
        
        // Start Transcribing before starting
        resultsTask = Task { [weak self] in
            var finalText = "" // FULL TEXT that gets appened on every time a phrase gets decipherd
            for try await result in transcriber.results {
                let text = String(result.text.characters)
                if result.isFinal { // checks if the current chunck/ Phrase is transcibed if so it adds to final text
                    finalText += text + " "
                } else {
                    self?.onPartialText?(finalText + text)
                }
            }
            return finalText.trimmingCharacters(in: .whitespaces)
        }
        
        // THIS CHUNK CLAUDE HELPED. I"M UNSURE OF THIS SPECIFC CHUNK!!!
        
        // Reserve Local before creating analyzer
        let locale = Locale.current
        // install the model if needed
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
        // reserve the locale for this app
        try await AssetInventory.reserve(locale: locale)
        
        
        // 1. Ask the analyzer what format it wants
        guard let analyzerFormat = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw TranscriptionError.transcriptionFailed
        }

        // 2. A stream you push audio into; the analyzer reads from the other end
        let (inputSequence, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        self.inputContinuation = continuation
        try await analyzer.start(inputSequence: inputSequence)

        // 3. A converter from the mic's format to the analyzer's format
        let inputNode = engine.inputNode
        let micFormat = inputNode.outputFormat(forBus: 0)
        guard let converter = AVAudioConverter(from: micFormat, to: analyzerFormat) else {
            throw TranscriptionError.couldNotCaptureMicrophone
        }

        // 4. Tap the mic: every buffer gets converted and pushed into the stream
        try inputNode
            .installAudioTap(
                onBus: 0,
                bufferSize: 4096,
                format: micFormat
            ) { buffer, _ in
            let ratio = analyzerFormat.sampleRate / micFormat.sampleRate
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 1
            guard let converted = AVAudioPCMBuffer(pcmFormat: analyzerFormat, frameCapacity: capacity) else { return }

            var fed = false
            var error: NSError?
            converter.convert(to: converted, error: &error) { _, status in
                if fed { status.pointee = .noDataNow; return nil }   // only hand over this one buffer
                fed = true
                status.pointee = .haveData
                let readOnlyBuffer =  buffer
                return AVAudioPCMBuffer(copying: readOnlyBuffer)

            }
            if error == nil, converted.frameLength > 0 {
                continuation.yield(AnalyzerInput(buffer: converted))
            }
        }

        engine.prepare()
        try engine.start()
        
        // CHUNK ENDS HERE
    }
    
    func stopAndGetText() async throws -> String{
        guard let analyzer, let resultsTask else {
                    throw TranscriptionError.nothingToStop
        }
        
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        inputContinuation?.finish()      // tells the analyzer: no more audio
        inputContinuation = nil
        
        try await analyzer.finalizeAndFinishThroughEndOfInput()
        
        let transcript = try await resultsTask.value
        
        // clean up
        self.resultsTask = nil
        self.analyzer = nil
        self.transcriber = nil
        
        return transcript
    }
}

enum TranscriptionError: Error, LocalizedError {
    case couldNotCaptureMicrophone
    case transcriptionFailed
    case speechUtilnotSetUp
    case nothingToStop

    var errorDescription: String? {
        switch self {
        case .couldNotCaptureMicrophone:
            return "Could not capture Mic"
        case .transcriptionFailed:
            return "Speech transcription failed."
        case .speechUtilnotSetUp:
            return "Speech Util is not setup. Call setUp() first"
        case .nothingToStop:
            return "Nothing to Stop capturing"
        }
    }
}

