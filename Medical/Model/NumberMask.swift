import Foundation

/// Hides document numbers in text on its way to an assistant: the text layer of
/// a PDF the server sends (DECISIONS п. 16), and every free text of the file for
/// an AI chat (`ArchiveDigest`, п. 20).
///
/// The instructions already tell an assistant not to copy passport, insurance,
/// card or specimen numbers; this makes sure it never receives them as text.
/// The page images still show them — a picture cannot be edited without
/// changing the original — so the instruction stays.
///
/// What is hidden: a number right after a word that announces one ("№",
/// "polis", "СНИЛС", "паспорт"…); any run of seven digits or more, with the
/// dots, dashes and slashes joined to it; the shapes of an insurance number
/// (`123-456-789 01`), a passport (`45 12 345678`), a US social
/// security number, a policy in groups of four, a phone number and a postal
/// code (`123456, City`). What stays: dates and times (at most four digits in a
/// row), values and reference ranges (`4.5`, `120-160`, `3.5 - 5.0`).
nonisolated enum NumberMask {

    static let placeholder = "[number hidden]"

    private static let rules: [NSRegularExpression] = [
        // Insurance number, passport, phone.
        #"(\b\d{3}-\d{3}-\d{3}[ -]\d{2}\b)"#,
        #"(\b\d{2} ?\d{2} \d{6}\b)"#,
        #"(\b\d{3}-\d{2}-\d{4}\b)"#,
        #"(\b(?!(?:19|20)\d\d[ -](?:19|20)\d\d\b)\d{4}(?:[ -]\d{4}){3}\b)"#,
        #"(\+\d[\d ()\-]{8,}\d)"#,
        // A postal code at the head of an address: "123456, City".
        #"(?<![\d.,])(\d{6})(?=,\s*\p{Lu})"#,
        // A number announced by a word. Only capitals and digits are taken
        // after it, so the words that follow are not.
        #"(?i:№|\bNo\.|\bномер\w*|\bсери[яи]|\bполис\w*|\bснилс|\bпаспорт\w*|\bкарт[аыу]\b|\bинн\b|\bиндекс\w*|\bомс\b|\bpolicy\b|\bpassport\b|\bSNILS\b|\bSSN\b|\bMRN\b|\bID\b)(?:\s+(?i:number|no|номер)\b)?\s*[:.№#]?\s*((?:[\p{Lu}\d]{1,6} ){0,2}[\p{Lu}\d][\p{Lu}\d\-/.]*\d[\p{Lu}\d\-/.]*|\d+)"#,
        // Seven digits or more in a row, with what is joined to them.
        #"((?:\d[\d.\-/]*)?\d{7,}(?:[\d.\-/]*\d)?)"#,
    ].map { try! NSRegularExpression(pattern: $0) }

    static func masked(_ text: String) -> String {
        var result = text
        for rule in rules {
            let source = result as NSString
            var pieces: [String] = []
            var cursor = 0
            for match in rule.matches(in: result, range: NSRange(location: 0, length: source.length)) {
                let number = match.range(at: 1)
                guard number.location != NSNotFound, number.location >= cursor else { continue }
                pieces.append(source.substring(with: NSRange(location: cursor, length: number.location - cursor)))
                pieces.append(placeholder)
                cursor = number.location + number.length
            }
            pieces.append(source.substring(from: cursor))
            result = pieces.joined()
        }
        return result
    }
}
