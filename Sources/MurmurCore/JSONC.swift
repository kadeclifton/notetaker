import Foundation

/// JSON with comments, the format of the settings file: `//` and `/* */` comments and trailing
/// commas are allowed. `strip` turns it into plain JSON for parsing. `lookup` finds a value by its
/// key path without parsing, so a setting can be changed while every comment and the layout around
/// it stay as they were.
enum JSONC {
    typealias Scalars = [Unicode.Scalar]

    /// Removes comments and trailing commas, leaving string contents alone.
    static func strip(_ input: String) -> String {
        let chars = Array(input.unicodeScalars)
        var out = String.UnicodeScalarView()
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if ch == "\"" {
                let end = skipString(chars, from: i)
                out.append(contentsOf: chars[i..<end])
                i = end
            } else if let end = skipComment(chars, at: i) {
                i = end
            } else if ch == ",", isTrailingComma(chars, at: i) {
                i += 1
            } else {
                out.append(ch)
                i += 1
            }
        }
        return String(out)
    }

    // MARK: - Finding values

    /// A key and where its value sits, as offsets into the text's unicode scalars.
    struct Member {
        var key: String
        var keyStart: Int
        var value: Range<Int>
    }

    /// An object's braces and members, in the order they are written.
    struct Object {
        var open: Int
        var close: Int
        var members: [Member]
    }

    enum Lookup {
        /// Where the value is. A key written twice has both places, so both can be changed.
        case found([Range<Int>])
        /// The path stops at `object`, which has no member named `remaining.first`.
        case missing(object: Object, remaining: [String])
    }

    /// Finds the value at `path` (e.g. ["transcription", "whisperCpp", "model"]). Nil when the text
    /// is not a JSONC object, or a key on the way is not an object.
    static func lookup(_ path: [String], in chars: Scalars) -> Lookup? {
        guard !path.isEmpty, var object = object(in: chars, at: skipTrivia(chars, from: 0)) else { return nil }
        for (index, key) in path.enumerated() {
            let matches = object.members.filter { $0.key == key }
            // When a key is written twice, the parser keeps the last one.
            guard let last = matches.last else { return .missing(object: object, remaining: Array(path[index...])) }
            if index == path.count - 1 { return .found(matches.map(\.value)) }
            guard let child = self.object(in: chars, at: last.value.lowerBound) else { return nil }
            object = child
        }
        return nil
    }

    /// The object that opens at `open`, or nil when there is none or it is malformed.
    static func object(in chars: Scalars, at open: Int) -> Object? {
        guard open < chars.count, chars[open] == "{" else { return nil }
        var members: [Member] = []
        var i = skipTrivia(chars, from: open + 1)
        while i < chars.count {
            if chars[i] == "}" { return Object(open: open, close: i, members: members) }
            guard chars[i] == "\"" else { return nil }
            let keyEnd = skipString(chars, from: i)
            guard keyEnd - 1 > i, chars[keyEnd - 1] == "\"" else { return nil }
            let key = String(String.UnicodeScalarView(chars[(i + 1)..<(keyEnd - 1)]))
            var j = skipTrivia(chars, from: keyEnd)
            guard j < chars.count, chars[j] == ":" else { return nil }
            j = skipTrivia(chars, from: j + 1)
            let valueEnd = skipValue(chars, from: j)
            guard valueEnd > j else { return nil }
            members.append(Member(key: key, keyStart: i, value: j..<valueEnd))
            i = skipTrivia(chars, from: valueEnd)
            if i < chars.count, chars[i] == "," {
                i = skipTrivia(chars, from: i + 1)
            } else if i < chars.count, chars[i] != "}" {
                return nil
            }
        }
        return nil
    }

    // MARK: - Scanning

    /// The end of the string that starts with the quote at `start` (exclusive).
    static func skipString(_ chars: Scalars, from start: Int) -> Int {
        var i = start + 1
        while i < chars.count {
            if chars[i] == "\\" { i += 2; continue }
            if chars[i] == "\"" { return i + 1 }
            i += 1
        }
        return chars.count
    }

    /// The end of the comment that starts at `i`, or nil when none starts there. A line comment
    /// ends before its line break, so the break is kept.
    static func skipComment(_ chars: Scalars, at i: Int) -> Int? {
        guard chars[i] == "/", i + 1 < chars.count else { return nil }
        if chars[i + 1] == "/" {
            var j = i + 2
            while j < chars.count, chars[j] != "\n" { j += 1 }
            return j
        }
        if chars[i + 1] == "*" {
            var j = i + 2
            while j < chars.count {
                if chars[j] == "*", j + 1 < chars.count, chars[j + 1] == "/" { return j + 2 }
                j += 1
            }
            return chars.count
        }
        return nil
    }

    /// The next position that is not whitespace or a comment.
    static func skipTrivia(_ chars: Scalars, from start: Int) -> Int {
        var i = start
        while i < chars.count {
            let c = chars[i]
            if c == " " || c == "\t" || c == "\n" || c == "\r" {
                i += 1
            } else if let end = skipComment(chars, at: i) {
                i = end
            } else {
                break
            }
        }
        return i
    }

    /// The end of the value that starts at `start` (exclusive): a string, an object or array with
    /// everything inside it, or a number, boolean or null.
    static func skipValue(_ chars: Scalars, from start: Int) -> Int {
        guard start < chars.count else { return start }
        if chars[start] == "\"" { return skipString(chars, from: start) }
        if chars[start] == "{" || chars[start] == "[" {
            var depth = 0
            var i = start
            while i < chars.count {
                let c = chars[i]
                if c == "\"" {
                    i = skipString(chars, from: i)
                    continue
                }
                if let end = skipComment(chars, at: i) {
                    i = end
                    continue
                }
                if c == "{" || c == "[" { depth += 1 }
                if c == "}" || c == "]" {
                    depth -= 1
                    if depth == 0 { return i + 1 }
                }
                i += 1
            }
            return chars.count
        }
        var i = start
        while i < chars.count, !",}] \t\r\n/".unicodeScalars.contains(chars[i]) { i += 1 }
        return i
    }

    /// Whether the comma at `i` is followed only by whitespace and comments before a closing brace
    /// or bracket.
    static func isTrailingComma(_ chars: Scalars, at i: Int) -> Bool {
        let next = skipTrivia(chars, from: i + 1)
        return next < chars.count && (chars[next] == "}" || chars[next] == "]")
    }
}
