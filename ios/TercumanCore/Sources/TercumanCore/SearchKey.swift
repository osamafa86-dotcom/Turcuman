import Foundation

/// The form in which history text and queries are compared (spec §5 "History").
public func searchKey(_ text: String) -> String {
    var scalars = String.UnicodeScalarView()
    for scalar in text.precomposedStringWithCanonicalMapping.unicodeScalars {
        switch scalar.value {
        case 0x064B...0x065F, 0x0670, 0x0640:
            continue  // Arabic diacritics and tatweel
        case 0x0623, 0x0625, 0x0622, 0x0671:
            scalars.append(Unicode.Scalar(0x0627)!)  // alef forms -> bare alef
        default:
            scalars.append(scalar)
        }
    }
    let lowered = String(scalars).lowercased(with: Locale(identifier: "tr"))
    var result = String.UnicodeScalarView()
    for scalar in lowered.unicodeScalars {
        switch scalar.value {
        case 0x0307:
            continue  // combining dot above
        case 0x0131:
            result.append("i")  // dotless i
        default:
            result.append(scalar)
        }
    }
    return String(result)
}

/// Whether `query` finds `text`. A blank query finds everything.
public func matches(_ query: String, in text: String) -> Bool {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty { return true }
    let key = searchKey(trimmed)
    if key.isEmpty { return true }  // a lone mark or tatweel: the empty string is in every text
    return searchKey(text).range(of: key, options: .literal) != nil
}
