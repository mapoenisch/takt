import Carbon
import SwiftUI

final class CaptureShortcut: ObservableObject {
    static let requested = Notification.Name("TaktQuickCaptureRequested")

    @Published private(set) var registered = false
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?

    func register() {
        guard handler == nil else { return }
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let target = GetApplicationEventTarget()
        let result = InstallEventHandler(target, { _, event, _ in
            var id = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                    nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr,
                  id.signature == 0x54414B54, id.id == 1 else { return OSStatus(eventNotHandledErr) }
            NotificationCenter.default.post(name: CaptureShortcut.requested, object: nil)
            return noErr
        }, 1, &type, nil, &handler)
        guard result == noErr else { return }

        let id = EventHotKeyID(signature: 0x54414B54, id: 1)
        registered = RegisterEventHotKey(UInt32(kVK_ANSI_N), UInt32(controlKey | shiftKey),
                                         id, target, 0, &hotKey) == noErr
    }

    deinit {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
    }
}
