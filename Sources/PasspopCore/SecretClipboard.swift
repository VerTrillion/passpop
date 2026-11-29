import AppKit

/// Clipboard access for secrets, shared by the CLI and the app.
public enum SecretClipboard {
    public static let clearAfter = 30  // seconds

    /// Copies a secret and returns the pasteboard's change count, which `clear(ifUnchangedSince:)` takes.
    public static func write(_ secret: String) throws -> Int {
        let item = NSPasteboardItem()
        item.setString(secret, forType: .string)
        // Clipboard managers that follow nspasteboard.org skip concealed items.
        item.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        let pasteboard = NSPasteboard.general
        pasteboard.prepareForNewContents(with: .currentHostOnly)  // stays off Universal Clipboard
        guard pasteboard.writeObjects([item]) else { throw PasspopError.io("cannot write to the clipboard.") }
        return pasteboard.changeCount
    }

    /// Clears the clipboard unless something else was copied in the meantime.
    public static func clear(ifUnchangedSince changeCount: Int) {
        if NSPasteboard.general.changeCount == changeCount { NSPasteboard.general.clearContents() }
    }
}
