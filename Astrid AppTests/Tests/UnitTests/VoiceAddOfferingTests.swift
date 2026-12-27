//  VoiceAddOfferingTests.swift
//  ADEV-745: voice add-task. Jon chose Apple's built-in on-device speech (SpeechAnalyzer /
//  SpeechTranscriber, iOS 26) over a downloaded WhisperKit model (2026-12-10), so nothing is
//  downloaded by the app and no server offering gates the mic: it shows when the OS can
//  transcribe on the device and the person has not turned voice add off in Settings.
//  The words land in the quick-add field after anything already typed, and the person adds the
//  task with the usual tap; the quick-add parser then reads dates, priority and lists from them.

import XCTest
@testable import Astrid_App

@MainActor
final class VoiceAddOfferingTests: XCTestCase {

    func test_ADEV745_micShowsOnlyWhenSpeechIsAvailableAndNotTurnedOff() {
        XCTAssertTrue(VoiceAdd.showsMic(speechAvailable: true, enabled: true))
        XCTAssertFalse(VoiceAdd.showsMic(speechAvailable: false, enabled: true))
        XCTAssertFalse(VoiceAdd.showsMic(speechAvailable: true, enabled: false))
    }

    func test_ADEV745_voiceAddIsOnByDefault() {
        let defaults = UserDefaults(suiteName: "ADEV745-\(UUID().uuidString)")!
        XCTAssertTrue(VoiceAdd.isEnabled(in: defaults))
        defaults.set(false, forKey: VoiceAdd.enabledKey)
        XCTAssertFalse(VoiceAdd.isEnabled(in: defaults))
    }

    func test_ADEV745_progressiveResultsReplaceTheVolatileTail() {
        var transcript = VoiceTranscript()
        transcript.apply("call", isFinal: false)
        XCTAssertEqual(transcript.text, "call")
        transcript.apply("call mom", isFinal: false)
        XCTAssertEqual(transcript.text, "call mom", "a newer guess replaces the older one, never appends to it")
        transcript.apply("Call mom", isFinal: true)
        XCTAssertEqual(transcript.text, "Call mom")
        transcript.apply(" tomorrow", isFinal: false)
        XCTAssertEqual(transcript.text, "Call mom tomorrow")
        transcript.apply(" tomorrow at 5", isFinal: true)
        XCTAssertEqual(transcript.text, "Call mom tomorrow at 5", "final segments join with one space")
    }

    func test_ADEV745_transcriptFollowsWhatWasTyped() {
        XCTAssertEqual(VoiceAdd.field(typed: "", transcript: "Call mom"), "Call mom")
        XCTAssertEqual(VoiceAdd.field(typed: "#home", transcript: "Call mom"), "#home Call mom")
        XCTAssertEqual(VoiceAdd.field(typed: "Buy milk ", transcript: " tomorrow "), "Buy milk tomorrow")
        XCTAssertEqual(VoiceAdd.field(typed: "Buy milk", transcript: "   "), "Buy milk", "silence changes nothing")
    }

    // ADEV-808: like WhatsApp, quick add's mic and + share one slot. An empty field shows the mic;
    // as soon as there is something to add, the slot becomes the +. While listening the slot stays
    // the stop button, even though the words are already filling the field, so dictation can always
    // be stopped.
    func test_ADEV808_micShowsOnlyWhileThereIsNothingToSend() {
        XCTAssertEqual(VoiceAdd.trailingControl(text: "", micAvailable: true, listening: false), .mic)
        XCTAssertEqual(VoiceAdd.trailingControl(text: "  \n", micAvailable: true, listening: false), .mic,
                       "whitespace is nothing to send")
        XCTAssertEqual(VoiceAdd.trailingControl(text: "Buy milk", micAvailable: true, listening: false), .submit)
        XCTAssertEqual(VoiceAdd.trailingControl(text: "", micAvailable: false, listening: false), .submit,
                       "no mic on this device: the add/send button stays where it was")
        XCTAssertEqual(VoiceAdd.trailingControl(text: "Call mom", micAvailable: true, listening: true), .mic,
                       "listening keeps the stop button, not the + the transcript would otherwise bring")
    }

    // ADEV-1351: a comment's mic sits inside the field, so send stays reachable while it listens.
    func test_ADEV1351_sendingOrEditingWhileListeningEndsTheDictation() {
        var dictation = VoiceDictation(typed: "Note:")
        XCTAssertEqual(dictation.hear("call"), "Note: call")
        XCTAssertEqual(dictation.hear("call mom"), "Note: call mom", "a newer guess replaces the older one")
        XCTAssertTrue(dictation.wrote("Note: call mom"))
        XCTAssertFalse(dictation.wrote(""), "sent: the words still arriving must not refill the box")
        XCTAssertFalse(dictation.wrote("Note: call mum"), "edited by hand")
    }

    func test_ADEV1351_onlyAUITestRunDrawsTheMicWithoutSpeech() {
        XCTAssertTrue(UITestSession.showsMic(arguments: ["Astrid", "-uiTesting", "-uiTestMic"]))
        XCTAssertFalse(UITestSession.showsMic(arguments: ["Astrid", "-uiTestMic"]))
        XCTAssertFalse(UITestSession.showsMic(arguments: ["Astrid", "-uiTesting"]))
    }
}
