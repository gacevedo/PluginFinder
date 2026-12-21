import Carbon.HIToolbox
import Foundation

/// A system-wide keyboard shortcut. Carbon's hot key API needs no Accessibility permission.
final class GlobalHotKey {
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private let action: () -> Void
    /// False when the system refused the shortcut. Carbon accepts shortcuts that other apps or
    /// macOS (⌘Space) already use, so true does not mean the key presses will reach us.
    private(set) var isRegistered = false

    /// `modifiers` uses Carbon flags (optionKey, cmdKey…).
    init(keyCode: Int, modifiers: Int, action: @escaping () -> Void) {
        self.action = action

        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let handler: EventHandlerUPP = { _, _, userData in
            guard let userData else { return OSStatus(eventNotHandledErr) }
            let hotKey = Unmanaged<GlobalHotKey>.fromOpaque(userData).takeUnretainedValue()
            MainActor.assumeIsolated { hotKey.action() }
            return noErr
        }
        InstallEventHandler(
            GetApplicationEventTarget(), handler, 1, &eventType,
            Unmanaged.passUnretained(self).toOpaque(), &handlerRef
        )

        let id = EventHotKeyID(signature: OSType(0x504C_4746), id: 1) // 'PLGF'
        let status = RegisterEventHotKey(
            UInt32(keyCode), UInt32(modifiers), id,
            GetApplicationEventTarget(), 0, &hotKeyRef
        )
        isRegistered = status == noErr
        if !isRegistered {
            NSLog("PluginFinder: could not register global hot key (status \(status))")
        }
    }

    isolated deinit {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        if let handlerRef { RemoveEventHandler(handlerRef) }
    }
}
