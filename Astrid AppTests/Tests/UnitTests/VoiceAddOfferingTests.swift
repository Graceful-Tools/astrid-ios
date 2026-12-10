//  VoiceAddOfferingTests.swift
//  ADEV-745 (web ADEV-768): voice add-task. The server names where the on-device speech model
//  comes from in `/api/v1/capabilities` → `speech.model`; absent means the mic is not offered.
//  The person opts in to the one-time download, and can turn voice add off.

import XCTest
@testable import Astrid_App

@MainActor
final class VoiceAddOfferingTests: XCTestCase {

    private func caps(_ json: String) throws -> ServerCapabilities {
        try JSONDecoder().decode(ServerCapabilities.self, from: Data(json.utf8))
    }

    private let astridSpeech = #"""
    { "speech": { "model": { "endpoint": "https://huggingface.co", "repo": "argmaxinc/whisperkit-coreml",
      "variant": "openai_whisper-large-v3-v20240930_turbo_632MB", "sizeBytes": 662700000 } } }
    """#

    func test_ADEV745_decodesTheOfferedModel() throws {
        let model = try XCTUnwrap(caps(astridSpeech).speech.model)
        XCTAssertEqual(model.endpoint.absoluteString, "https://huggingface.co")
        XCTAssertEqual(model.repo, "argmaxinc/whisperkit-coreml")
        XCTAssertEqual(model.variant, "openai_whisper-large-v3-v20240930_turbo_632MB")
        XCTAssertEqual(model.sizeBytes, 662_700_000)
    }

    func test_ADEV745_absentSpeechOffersNothing() throws {
        XCTAssertNil(try caps("{}").speech.model)
        XCTAssertNil(ServerCapabilities.permissive.speech.model, "failing open must not send anyone to a third party")
    }

    func test_ADEV745_rejectsAnUnsafeModel() throws {
        let bad = [
            #"{ "speech": { "model": { "endpoint": "http://huggingface.co", "repo": "a/b", "variant": "v", "sizeBytes": 1 } } }"#,
            #"{ "speech": { "model": { "endpoint": "https://u:p@huggingface.co", "repo": "a/b", "variant": "v", "sizeBytes": 1 } } }"#,
            #"{ "speech": { "model": { "endpoint": "https://huggingface.co", "repo": "../etc", "variant": "v", "sizeBytes": 1 } } }"#,
            #"{ "speech": { "model": { "endpoint": "https://huggingface.co", "repo": "a/b", "variant": "v/../x", "sizeBytes": 1 } } }"#,
            #"{ "speech": { "model": { "endpoint": "https://huggingface.co", "repo": "a/b", "variant": "v", "sizeBytes": 0 } } }"#,
            #"{ "speech": { "model": "nonsense" } }"#,
        ]
        for json in bad {
            XCTAssertNil(try caps(json).speech.model, json)
        }
        // A bad speech block never blanks out the rest of the capabilities.
        let mixed = try caps(#"{ "auth": { "github": true }, "speech": { "model": 7 } }"#)
        XCTAssertTrue(mixed.auth.github)
    }

    func test_ADEV745_micShowsOnlyWhenOfferedAndNotTurnedOff() throws {
        let model = try XCTUnwrap(caps(astridSpeech).speech.model)
        XCTAssertEqual(VoiceAdd.state(model: nil, enabled: true, modelInstalled: false), .hidden)
        XCTAssertEqual(VoiceAdd.state(model: model, enabled: false, modelInstalled: true), .hidden)
        XCTAssertEqual(VoiceAdd.state(model: model, enabled: true, modelInstalled: false), .needsDownload(bytes: 662_700_000))
        XCTAssertEqual(VoiceAdd.state(model: model, enabled: true, modelInstalled: true), .ready)
    }

    func test_ADEV745_downloadWaitsForWiFiWhenAsked() {
        XCTAssertTrue(VoiceAdd.mayDownload(wifiOnly: false, onExpensiveNetwork: true))
        XCTAssertFalse(VoiceAdd.mayDownload(wifiOnly: true, onExpensiveNetwork: true))
        XCTAssertTrue(VoiceAdd.mayDownload(wifiOnly: true, onExpensiveNetwork: false))
    }
}
