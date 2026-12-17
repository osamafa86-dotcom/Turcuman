// What the handheld layout shows and what its controls may do (spec section 5, "Handheld"), and the limits of the
// texts the conversation sends: rules the app draws and forwards, kept here so that they are tested on Linux.
import Foundation

/// The most a text may hold, in UTF-16 units (A16): what is replayed, and a word the owner types in the fix sheet.
public enum TextLimits {
    public static let replay = 2000
    public static let fix = 200

    /// `text` cut to the longest run of whole characters from its start that holds at most `fix` UTF-16 units: what
    /// the fix sheet's field keeps of what was typed or pasted.
    public static func typedFix(_ text: String) -> String {
        guard text.utf16.count > fix else { return text }
        var units = 0
        var end = text.startIndex
        for character in text {
            let size = character.utf16.count
            if units + size > fix { break }
            units += size
            end = text.index(after: end)
        }
        return String(text[..<end])
    }

    /// Whether a typed word can be confirmed: it holds more than blanks.
    public static func canConfirmFix(_ text: String) -> Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// One utterance as the handheld layout shows it (A54): the owner reads it, so its headline is the utterance's line
/// on the owner half (Arabic) and the guest half's line stands under it; until the owner half has a line (a guest's
/// sentence not translated yet) the guest half's line is the headline alone.
public struct HandheldExchange: Equatable, Identifiable, Sendable {
    public let id: String
    public let role: Who
    public let headline: Line
    /// The guest half's line under an owner-half headline; nil otherwise.
    public let translation: Line?
    /// What the replay button speaks: the translation of what was said, as stored (the guest half's line for the
    /// owner's sentence, the owner half's for the guest's); nil until it is there.
    public let replayTarget: Line?
    /// A flagged word of the headline opens the fix sheet: the owner's sentence as heard (its owner-half line).
    public let fixable: Bool

    public init(id: String, role: Who, mine: Line?, guest: Line?) {
        self.id = id
        self.role = role
        headline = mine ?? guest ?? Line(id: id, role: role, lang: .ar, text: "", flags: [], level: .live, failed: false)
        translation = mine == nil ? nil : guest
        replayTarget = role == .me ? guest : mine
        fixable = role == .me && mine != nil
    }

    /// Whether the replay button can be used: there is a translation, replay is possible now (`canReplay`), and the
    /// translation holds at most `TextLimits.replay` UTF-16 units.
    public func replayEnabled(canReplay: Bool) -> Bool {
        guard let target = replayTarget else { return false }
        return canReplay && target.text.utf16.count <= TextLimits.replay
    }
}

/// The exchanges of the conversation, oldest first, from the lines of both halves (each oldest first, in the order of
/// the conversation): one per utterance, with its line on either half. A line on one half only is placed among the
/// others in the order of its own half.
public func handheldExchanges(owner: [Line], guest: [Line]) -> [HandheldExchange] {
    let ownerIds = Set(owner.map(\.id))
    var guestById: [String: Line] = [:]
    for line in guest { guestById[line.id] = line }
    var out: [HandheldExchange] = []
    var j = 0
    func guestOnly(_ line: Line) -> HandheldExchange {
        HandheldExchange(id: line.id, role: line.role, mine: nil, guest: line)
    }
    for line in owner {
        if let theirs = guestById[line.id] {
            // The guest-only lines that come before this shared one.
            while j < guest.count && guest[j].id != line.id {
                if !ownerIds.contains(guest[j].id) { out.append(guestOnly(guest[j])) }
                j += 1
            }
            j += 1
            out.append(HandheldExchange(id: line.id, role: line.role, mine: line, guest: theirs))
        } else {
            out.append(HandheldExchange(id: line.id, role: line.role, mine: line, guest: nil))
        }
    }
    while j < guest.count {
        if !ownerIds.contains(guest[j].id) { out.append(guestOnly(guest[j])) }
        j += 1
    }
    return out
}

extension ConversationUi {
    /// Whose voice the handheld waveform shows: the speaker while a voice is heard (listening) or spoken (reading) on
    /// either half; nil otherwise, when it rests flat.
    public var voicedSpeaker: Who? {
        let voiced = [ownerCaption, guestCaption].contains { $0?.kind == .listening || $0?.kind == .reading }
        return voiced ? speaker : nil
    }
}
