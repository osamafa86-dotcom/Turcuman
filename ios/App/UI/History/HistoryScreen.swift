// iOS 11 History (and Android A3): the saved conversations by day, searchable (spec section 5, "History"; I35).
import Foundation
import Observation
import SwiftUI
import TercumanCore

/// What the history screen lists: the store's conversations for `query`, in day sections (`historySections`), with
/// the texts the core gives. Reloaded when the query changes, when the screen appears and after a delete, so a day
/// with no conversation left has no header. When the store fails, nothing changes on the screen: a read that fails
/// keeps the rows already shown (none if nothing was read yet), a delete that fails keeps its row; the failure is
/// logged in debug builds (`StoreFailure`).
@MainActor @Observable final class HistoryList {
    var query = ""
    private(set) var sections: [HistorySection] = []

    private let store: any HistoryStore
    private let strings: Strings
    private let now: @MainActor () -> Date
    private let timeZone: TimeZone

    init(store: any HistoryStore, strings: Strings, now: @escaping @MainActor () -> Date, timeZone: TimeZone) {
        self.store = store
        self.strings = strings
        self.now = now
        self.timeZone = timeZone
        reload()
    }

    func reload() {
        do {
            let listed = try store.list(query: query)
            sections = historySections(listed, now: now(), timeZone: timeZone, strings: strings)
        } catch {
            StoreFailure.log("history.list", error)
        }
    }

    /// Deletes conversation `id` (the row's swipe action and its screen-reader action), then lists again.
    func delete(_ id: Int) {
        do {
            try store.delete(id: id)
        } catch {
            StoreFailure.log("history.delete", error)
            return
        }
        reload()
    }
}

/// iOS 11 History. The way back and the title, the search field (it stays above the keyboard; the list scrolls under
/// it), then the conversations under their day headers, newest first: each a `SessionRow` that opens it, deleted by
/// swiping it to its trailing edge (the left in right-to-left) or by the screen reader's action `a11y.delete`, with no
/// confirmation. An empty history shows the title and the search field only. In the mode of the system appearance,
/// right to left.
struct HistoryScreen: View {
    @State private var list: HistoryList
    private let strings: Strings
    private let onOpen: (Int) -> Void
    private let onBack: () -> Void

    /// `now` and `timeZone` place the conversations in days (`Date()` and `TimeZone.current` in the app); `onOpen`
    /// gets the id of the conversation tapped.
    init(
        store: any HistoryStore, strings: Strings, now: @escaping @MainActor () -> Date = { Date() },
        timeZone: TimeZone = .current, onOpen: @escaping (Int) -> Void, onBack: @escaping () -> Void
    ) {
        self.init(
            list: HistoryList(store: store, strings: strings, now: now, timeZone: timeZone), strings: strings,
            onOpen: onOpen, onBack: onBack)
    }

    /// The screen over a list made by the caller (tests change its query).
    init(list: HistoryList, strings: Strings, onOpen: @escaping (Int) -> Void, onBack: @escaping () -> Void) {
        _list = State(initialValue: list)
        self.strings = strings
        self.onOpen = onOpen
        self.onBack = onBack
    }

    var body: some View {
        HistoryContent(list: list, strings: strings, onOpen: onOpen, onBack: onBack)
            .environment(\.layoutDirection, .rightToLeft)
            .systemThemeScope()
    }
}

/// The screen inside its theme.
private struct HistoryContent: View {
    @Bindable var list: HistoryList
    let strings: Strings
    let onOpen: (Int) -> Void
    let onBack: () -> Void
    @Environment(\.palette) private var palette

    var body: some View {
        let deleteLabel = strings.get("a11y.delete", .ar)
        VStack(spacing: 0) {
            ScreenHeader(title: strings.get("history.title", .ar), backLabel: strings.get("a11y.back", .ar), onBack: onBack)
            SearchField(text: $list.query, placeholder: strings.get("history.search", .ar))
                .padding(.horizontal, Tokens.space[6])
                .padding(.top, Tokens.space[5])
            List {
                ForEach(list.sections) { section in
                    SectionHeader(section.header)
                        .padding(.top, Tokens.space[5])
                        .listItem(palette)
                    ForEach(section.rows) { row in
                        SessionRow(title: row.title, meta: row.meta, time: row.time, action: { onOpen(row.id) })
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive, action: { list.delete(row.id) }, label: {
                                    Label(deleteLabel, image: "trash")
                                })
                                .tint(palette.meSolid)
                            }
                            .accessibilityAction(named: Text(deleteLabel)) { list.delete(row.id) }
                            .listItem(palette)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .environment(\.defaultMinListRowHeight, 0)
        }
        .background(palette.surfaceBase.ignoresSafeArea())
        .onChange(of: list.query) { list.reload() }
        .onAppear { list.reload() }
    }
}

extension View {
    /// A row of a screen's list drawn by its own component: 24 pt from the sides, on `surface/base`, without the
    /// list's own separator (the rows draw theirs).
    fileprivate func listItem(_ palette: Palette) -> some View {
        listRowInsets(EdgeInsets(top: 0, leading: Tokens.space[6], bottom: 0, trailing: Tokens.space[6]))
            .listRowSeparator(.hidden)
            .listRowBackground(palette.surfaceBase)
    }
}
