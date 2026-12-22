import XCTest
@testable import Screenroom

final class MicrophonesTests: XCTestCase {
    private let headset = MicrophoneDevice(id: "headset", name: "Headset", isBuiltIn: false)
    private let builtIn = MicrophoneDevice(id: "built-in", name: "MacBook Pro Microphone", isBuiltIn: true)
    private let usb = MicrophoneDevice(id: "usb", name: "USB Microphone", isBuiltIn: false)

    func testBuiltInMicrophoneWinsOverSystemDefaultUntilOneIsChosen() {
        XCTAssertEqual(Microphones.resolve(preferredID: "", connected: [headset, builtIn], defaultID: "headset"), builtIn)
    }

    func testChosenMicrophoneIsUsedWhileConnected() {
        XCTAssertEqual(Microphones.resolve(preferredID: "usb", connected: [builtIn, usb], defaultID: "built-in"), usb)
        XCTAssertEqual(Microphones.resolve(preferredID: "usb", connected: [builtIn], defaultID: "built-in"), builtIn)
    }

    func testMacWithoutBuiltInMicrophoneUsesSystemDefault() {
        XCTAssertEqual(Microphones.resolve(preferredID: "", connected: [headset, usb], defaultID: "usb"), usb)
        XCTAssertNil(Microphones.resolve(preferredID: "", connected: [], defaultID: nil))
    }
}
