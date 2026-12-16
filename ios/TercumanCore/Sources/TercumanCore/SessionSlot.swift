// One live session per install, and who has the phone's audio (spec section 5, "History"; ruling I37).
import Foundation

/// Who holds the one live session of this install: the engine closes an older connection of the same install with
/// 4409, which would end it for good. The holder also owns the phone's audio: whoever takes the slot sets the
/// player's and the route's listeners to its own handlers right after `take` returns, and nobody keeps or puts back
/// another's handlers.
@MainActor public final class SessionSlot {
    private var holder: SessionClient?
    private var onLost: (@MainActor () -> Void)?

    public init() {}

    /// Makes `client` the holder. When another client held the slot, it is stopped (it says `bye`) and then its
    /// holder's `onLost` is called, both before `take` returns. Taking the slot with the client that holds it calls
    /// nothing and keeps its `onLost`.
    public func take(_ client: SessionClient, onLost: (@MainActor () -> Void)? = nil) {
        guard holder !== client else { return }
        let previous = holder
        let lost = self.onLost
        holder = client
        self.onLost = onLost
        previous?.stop()
        if previous != nil { lost?() }
    }

    /// Forgets `client` and its `onLost` if it holds the slot.
    public func release(_ client: SessionClient) {
        guard holder === client else { return }
        holder = nil
        onLost = nil
    }
}
