import Foundation
import PasspopCore

enum Terminal {
    static var typing: Bool { isatty(STDIN_FILENO) == 1 }

    /// Reads one line without echo. From a pipe it takes the line as given.
    static func readSecret(prompt: String) throws -> String {
        guard typing else {
            guard let line = readLine() else { throw PasspopError.invalid("no input.") }
            return line
        }
        var buffer = [CChar](repeating: 0, count: 1024)
        guard readpassphrase(prompt, &buffer, buffer.count, RPP_ECHO_OFF) != nil else {
            throw PasspopError.invalid("cannot read from the terminal.")
        }
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// Asks twice when typed; a piped password is taken as given.
    static func newPassword() throws -> String {
        let password = try readSecret(prompt: "Password: ")
        guard !password.isEmpty else { throw PasspopError.invalid("the password cannot be empty.") }
        if typing, try readSecret(prompt: "Again: ") != password {
            throw PasspopError.invalid("the two passwords differ. Nothing was saved.")
        }
        return password
    }

    static func confirm(_ question: String) -> Bool {
        write(question)
        return readLine()?.lowercased() == "y"
    }

    /// Shows text on the terminal's alternate screen, so it never enters the scrollback.
    static func showOnce(_ text: String) {
        guard typing, isatty(STDOUT_FILENO) == 1 else { return print(text) }
        write("\u{1B}[?1049h\u{1B}[H\(text)\n\nPress Return when it is written down. ")
        _ = readLine()
        write("\u{1B}[?1049l")
    }

    /// Unbuffered, so a prompt without a newline shows before the read.
    private static func write(_ text: String) {
        FileHandle.standardOutput.write(Data(text.utf8))
    }
}
