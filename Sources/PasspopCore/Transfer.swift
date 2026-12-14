import Foundation

/// Comma-separated values as browsers and password managers export them (RFC 4180).
enum CSV {
    /// Rows of fields. A quoted field may hold commas, doubled quotes and line breaks.
    static func parse(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        let characters = Array(text)
        var index = 0
        while index < characters.count {
            let character = characters[index]
            index += 1
            if quoted {
                if character != "\"" {
                    field.append(character)
                } else if index < characters.count, characters[index] == "\"" {
                    field.append("\"")  // a doubled quote is one literal quote
                    index += 1
                } else {
                    quoted = false
                }
            } else if character == "\"" {
                quoted = true
            } else if character == "," {
                row.append(field)
                field = ""
            } else if character.isNewline {
                row.append(field)
                field = ""
                rows.append(row)
                row = []
            } else {
                field.append(character)
            }
        }
        if !field.isEmpty || !row.isEmpty { rows.append(row + [field]) }
        return rows.filter { $0 != [""] }  // blank lines
    }

    static func quote(_ field: String) -> String {
        "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}

public struct ImportResult: Equatable, Sendable {
    public var added = 0
    /// Accounts already in the vault, as "service / account". Their passwords are left alone.
    public var skipped: [String] = []
    /// Rows without a password, or with neither a URL nor a name.
    public var unusable = 0
}

extension Vault {
    /// The account name given to an imported login that has no user name.
    static let noUsername = "no-username"

    /// Adds the logins of a CSV exported by a browser or another password manager. Columns are found by
    /// their header, so files from Chrome, Safari, Firefox, Bitwarden and 1Password all work.
    ///
    /// The service is the site's host, so every account of one site lands in one service; the name column
    /// is used only when a row has no URL. A `group` or `folder` column becomes the account's group.
    /// Notes and one-time-code secrets are not imported. Nothing already in the vault is changed.
    public mutating func importCSV(_ text: String) throws -> ImportResult {
        let rows = CSV.parse(text)
        // Letters only, so "login_username" and a byte-order mark before the first header both match.
        let header = (rows.first ?? []).map { $0.lowercased().filter(\.isLetter) }
        func column(_ names: String...) -> Int? { header.firstIndex(where: names.contains) }
        let url = column("url", "loginuri")
        let name = column("name", "title")
        let username = column("username", "loginusername")
        let group = column("group", "folder")
        guard let password = column("password", "loginpassword"), url != nil || name != nil else {
            throw PasspopError.invalid("this CSV needs a header row with a password column and a url or name column.")
        }

        var result = ImportResult()
        for row in rows.dropFirst() {
            func value(_ index: Int?) -> String {
                guard let index, index < row.count else { return "" }
                return row[index]
            }
            func trimmed(_ index: Int?) -> String { value(index).trimmingCharacters(in: .whitespaces) }

            var service = Self.host(trimmed(url))
            if service.isEmpty { service = trimmed(name) }
            let account = trimmed(username).isEmpty ? Self.noUsername : trimmed(username)
            let secret = value(password)  // kept exactly, spaces included
            guard !service.isEmpty, !secret.isEmpty else {
                result.unusable += 1
                continue
            }
            if contains(service: service, account: account) {
                result.skipped.append("\(service) / \(account)")
            } else {
                try add(service: service, account: account, password: secret, group: trimmed(group))
                result.added += 1
            }
        }
        return result
    }

    /// Every login as CSV, in Chrome's column order, so browsers and other managers can read it.
    /// The group comes last, where a reader that does not know the column ignores it.
    public var csv: String {
        let lines = grouped.flatMap(\.entries).map { entry in
            [entry.service, "", entry.account, entry.password, entry.group ?? ""].map(CSV.quote).joined(separator: ",")
        }
        return (["name,url,username,password,group"] + lines).joined(separator: "\n") + "\n"
    }

    /// "https://www.github.com/login" gives "github.com". Empty when the text is not a URL with a host.
    private static func host(_ url: String) -> String {
        // Bitwarden puts several URLs in one field, separated by commas; the first names the site.
        let first = String(url.split(separator: ",").first ?? "")
        guard let host = URL(string: first)?.host?.lowercased() else { return "" }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}
