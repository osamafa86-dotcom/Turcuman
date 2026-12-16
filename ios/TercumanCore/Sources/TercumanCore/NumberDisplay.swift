import Foundation

/// A line as it is drawn: `text` with grouped numbers wrapped, `flags` moved to match.
public struct DisplayText: Equatable, Sendable {
    public let text: String
    public let flags: [Flag]

    public init(text: String, flags: [Flag]) {
        self.text = text
        self.flags = flags
    }
}

private let ltrIsolate: UInt16 = 0x2066
private let popIsolate: UInt16 = 0x2069
private let space: UInt16 = 0x20
private let noBreakSpace: UInt16 = 0xA0

private let numberPattern: NSRegularExpression = {
    let group = "(?:\\([0-9]+\\)|[0-9]+(?:[.,:/][0-9]+)*)"
    // The pattern is a constant; a failure here is a programming error caught by every test.
    return try! NSRegularExpression(pattern: "\\+?\(group)(?:[ -]?\(group))*")
}()

/// Steps 1-4: each number written in groups is wrapped in U+2066 ... U+2069 and the flags move with the
/// characters they covered. A flag that is empty or lies outside `text` is left out. Offsets are UTF-16.
public func displayText(_ text: String, flags: [Flag] = []) -> DisplayText {
    let units = Array(text.utf16)
    let whole = NSRange(location: 0, length: units.count)

    // Half-open UTF-16 spans of the candidates that are wrapped.
    var spans: [Range<Int>] = []
    for match in numberPattern.matches(in: text, range: whole) {
        let lo = match.range.location
        let hi = lo + match.range.length
        let candidate = units[lo..<hi]
        let grouped = candidate.first == 0x2B
            || candidate.contains(space)
            || candidate.contains(0x28)
            || candidate.filter({ $0 == 0x2D }).count >= 2
        if grouped { spans.append(lo..<hi) }
    }

    var out: [UInt16] = []
    out.reserveCapacity(units.count + spans.count * 2)
    var last = 0
    for s in spans {
        out.append(contentsOf: units[last..<s.lowerBound])
        out.append(ltrIsolate)
        out.append(contentsOf: units[s])
        out.append(popIsolate)
        last = s.upperBound
    }
    out.append(contentsOf: units[last...])

    // Where character `i` of the original lands: two marks per wrapped number before it, and the opening
    // mark of the number it sits in.
    func newIndex(_ i: Int) -> Int {
        var shift = 0
        for s in spans {
            if s.upperBound - 1 < i { shift += 2 } else if s.lowerBound <= i { shift += 1 }
        }
        return i + shift
    }
    let moved = flags
        .filter { $0.start >= 0 && $0.start < $0.end && $0.end <= units.count }
        .map { Flag(n: $0.n, start: newIndex($0.start), end: newIndex($0.end - 1) + 1) }
    return DisplayText(text: String(decoding: out, as: UTF16.self), flags: moved)
}

/// Steps 1-5: what a view draws. As `displayText`, and every space inside a wrapped number becomes a
/// no-break space so the number does not break across lines. Same UTF-16 length, so the flags still fit.
public func drawnText(_ text: String, flags: [Flag] = []) -> DisplayText {
    let display = displayText(text, flags: flags)
    var units = Array(display.text.utf16)
    var inside = false
    for i in units.indices {
        switch units[i] {
        case ltrIsolate: inside = true
        case popIsolate: inside = false
        case space: if inside { units[i] = noBreakSpace }
        default: break
        }
    }
    return DisplayText(text: String(decoding: units, as: UTF16.self), flags: display.flags)
}
