import AppKit

final class CaptureService: NSObject, NSApplicationDelegate, ObservableObject {
    @Published var text: String?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.servicesProvider = self
    }

    @objc func captureText(_ pasteboard: NSPasteboard, userData: String,
                           error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard let value = pasteboard.string(forType: .string), value.contains(where: { !$0.isWhitespace }) else {
            error.pointee = "Die Auswahl enthält keinen Text."
            return
        }
        text = value
    }
}
