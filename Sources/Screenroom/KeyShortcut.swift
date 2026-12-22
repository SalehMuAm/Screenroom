import AppKit
import Carbon

enum ShortcutAction: String, CaseIterable { case screenshot, recording }

/// A global key combination, stored as Carbon key and modifier codes.
struct KeyShortcut: Equatable {
    let keyCode: UInt32
    let modifiers: UInt32

    static let defaults: [ShortcutAction: KeyShortcut] = [
        .screenshot: KeyShortcut(keyCode: UInt32(kVK_ANSI_6), modifiers: UInt32(cmdKey | shiftKey)),
        .recording: KeyShortcut(keyCode: UInt32(kVK_ANSI_7), modifiers: UInt32(cmdKey | shiftKey))
    ]

    init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// Nil unless the keys include Command, Control, or Option. Anything less would
    /// take ordinary typing away from every other app.
    init?(keyCode: UInt16, flags: NSEvent.ModifierFlags) {
        var modifiers = 0
        if flags.contains(.command) { modifiers |= cmdKey }
        if flags.contains(.option) { modifiers |= optionKey }
        if flags.contains(.control) { modifiers |= controlKey }
        guard modifiers != 0 else { return nil }
        if flags.contains(.shift) { modifiers |= shiftKey }
        self.init(keyCode: UInt32(keyCode), modifiers: UInt32(modifiers))
    }

    init?(stored: String) {
        let parts = stored.split(separator: ",").compactMap { UInt32($0) }
        guard parts.count == 2 else { return nil }
        self.init(keyCode: parts[0], modifiers: parts[1])
    }

    var stored: String { "\(keyCode),\(modifiers)" }

    /// For showing on screen, where right-to-left text would otherwise reverse the symbols.
    var displayLabel: String { label.leftToRight }

    var label: String {
        var text = ""
        if modifiers & UInt32(controlKey) != 0 { text += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { text += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { text += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { text += "⌘" }
        return text + Self.keyName(keyCode)
    }

    /// True for combinations macOS handles itself, such as its own screenshot keys.
    var isReservedBySystem: Bool {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr, let entries = list?.takeRetainedValue() as? [[String: Any]] else { return false }
        return entries.contains {
            ($0[kHISymbolicHotKeyEnabled] as? Bool) == true
                && ($0[kHISymbolicHotKeyCode] as? Int) == Int(keyCode)
                && ($0[kHISymbolicHotKeyModifiers] as? Int) == Int(modifiers)
        }
    }

    private static let namedKeys: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦", kVK_Escape: "⎋",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8",
        kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15",
        kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20"
    ]

    /// Uses the Latin layout so the label matches the key caps on any keyboard.
    private static func keyName(_ keyCode: UInt32) -> String {
        if let name = namedKeys[Int(keyCode)] { return name }
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "#\(keyCode)" }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        var deadKeys: UInt32 = 0, length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes { bytes in
            UCKeyTranslate(bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0,
                           UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeys, characters.count, &length, &characters)
        }
        guard status == noErr, length > 0 else { return "#\(keyCode)" }
        return String(utf16CodeUnits: characters, count: length).uppercased()
    }
}

struct ShortcutPreferences {
    private let defaults: UserDefaults
    private var values: [ShortcutAction: KeyShortcut] = [:]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        for action in ShortcutAction.allCases {
            values[action] = defaults.string(forKey: Self.key(action)).flatMap(KeyShortcut.init(stored:)) ?? KeyShortcut.defaults[action]
        }
    }

    private static func key(_ action: ShortcutAction) -> String { "\(action.rawValue)Shortcut" }

    subscript(action: ShortcutAction) -> KeyShortcut { values[action] ?? KeyShortcut.defaults[action]! }
    var areDefault: Bool { values == KeyShortcut.defaults }

    func canUse(_ shortcut: KeyShortcut, for action: ShortcutAction) -> Bool {
        // macOS lists ⇧⌘6 for Touch Bar screenshots even on Macs without one, so the
        // built-in choices are always allowed.
        (shortcut == KeyShortcut.defaults[action] || !shortcut.isReservedBySystem) && !values.contains { $0.key != action && $0.value == shortcut }
    }

    mutating func set(_ shortcut: KeyShortcut, for action: ShortcutAction) {
        values[action] = shortcut
        defaults.set(shortcut.stored, forKey: Self.key(action))
    }

    mutating func reset() {
        values = KeyShortcut.defaults
        ShortcutAction.allCases.forEach { defaults.removeObject(forKey: Self.key($0)) }
    }
}
