import XCTest
@testable import Breezy

final class ScriptFollowerTests: XCTestCase {
    private let ten = "zero one two three four five six seven eight nine"

    func testFollowsInOrder() {
        var f = ScriptFollower(script: ten)
        f.ingest(["zero"])
        XCTAssertEqual(f.cursor, 1)
        f.ingest(["zero", "one", "two"])
        XCTAssertEqual(f.cursor, 3)
    }

    func testRepeatedPartialDoesNotMove() {
        var f = ScriptFollower(script: ten)
        f.ingest(["zero", "one"])
        XCTAssertFalse(f.ingest(["zero", "one"]))
        XCTAssertEqual(f.cursor, 2)
    }

    func testCatchesUpWhenWordsAreSkipped() {
        var f = ScriptFollower(script: ten)
        f.ingest(["four", "five", "six"])
        XCTAssertEqual(f.cursor, 7)
    }

    func testIgnoresOffScriptTalk() {
        var f = ScriptFollower(script: ten)
        f.ingest(["zero", "one"])
        f.ingest(["banana", "apple", "pizza"])
        XCTAssertEqual(f.cursor, 2)
    }

    func testSingleCommonWordFarAheadIsIgnored() {
        var f = ScriptFollower(script: "we will go to the park and then the shop")
        f.ingest(["the"])
        XCTAssertEqual(f.cursor, 0)
    }

    func testGoesBackWhenALineIsRepeated() {
        var f = ScriptFollower(script: ten)
        f.ingest(["four", "five", "six"])
        XCTAssertEqual(f.cursor, 7)
        f.ingest(["two", "three", "four"])
        XCTAssertEqual(f.cursor, 5)
    }

    func testPunctuationAndCaseIgnored() {
        var f = ScriptFollower(script: "Hi, I'm Tejas. This is Breezy!")
        f.ingest(["hi", "im", "tejas"])
        XCTAssertEqual(f.cursor, 3)
    }

    func testSmallMishearingStillMatches() {
        var f = ScriptFollower(script: "the teleprompter follows your voice")
        f.ingest(["the", "telepromter", "follows"])
        XCTAssertEqual(f.cursor, 3)
    }

    func testHindiSpellingVariants() {
        XCTAssertEqual(ScriptFollower.normalize("हूँ।"), ScriptFollower.normalize("हूं"))
        XCTAssertEqual(ScriptFollower.normalize("नज़र"), ScriptFollower.normalize("नजर"))
        var f = ScriptFollower(script: SampleScript.hindi)
        f.ingest(["नमस्ते", "मैं", "तेजस", "हूं"])
        XCTAssertEqual(f.cursor, 4)
    }

    func testParagraphsAndJump() {
        var f = ScriptFollower(script: "one two\n\nthree four")
        XCTAssertEqual(f.paragraphs.count, 2)
        f.jump(to: 3)
        XCTAssertEqual(f.cursor, 3)
        f.jump(to: 99)
        XCTAssertTrue(f.isFinished)
    }
}

final class CameraSettingsTests: XCTestCase {
    func testDefaultsAreFront4K30AutoSave() {
        let s = CameraSettings()
        XCTAssertEqual(s.position, .front)
        XCTAssertEqual(s.resolution, .uhd4K)
        XCTAssertEqual(s.fps, 30)
        XCTAssertTrue(s.autoSaveToPhotos)
        XCTAssertFalse(s.mirrorFront)
    }

    func testSettingsRoundTrip() throws {
        var s = CameraSettings()
        s.position = .back; s.fps = 60; s.resolution = .hd1080; s.stabilization = .cinematic
        let back = try JSONDecoder().decode(CameraSettings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back, s)
    }

    func testTakeFileNameIsMovInTakesFolder() {
        let url = TakeStore.newURL()
        XCTAssertEqual(url.pathExtension, "mov")
        XCTAssertEqual(url.deletingLastPathComponent().lastPathComponent, "Takes")
        XCTAssertTrue(url.lastPathComponent.hasPrefix("Breezy "))
    }
}

final class CameraSettingsUpgradeTests: XCTestCase {
    func testOldSettingsWithoutNewFieldsStillLoad() throws {
        let old = #"{"position":"back","resolution":"hd1080","fps":60,"stabilization":"standard","mirrorFront":true,"autoSaveToPhotos":false}"#
        let s = try JSONDecoder().decode(CameraSettings.self, from: Data(old.utf8))
        XCTAssertEqual(s.position, .back)
        XCTAssertEqual(s.fps, 60)
        XCTAssertTrue(s.mirrorFront)
        XCTAssertTrue(s.hdr)       // new fields get their defaults
        XCTAssertTrue(s.stereo)
    }

    func testDefaultStabilisationIsAuto() {
        XCTAssertEqual(CameraSettings().stabilization, .auto)
    }
}
