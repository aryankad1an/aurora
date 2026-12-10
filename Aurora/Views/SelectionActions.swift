import SwiftUI

/// A noun with singular/plural forms, so selection UI copy reads correctly
/// ("1 company" vs "3 companies") without each screen hand-rolling the grammar.
struct SelectionNoun {
    let singular: String
    let plural: String

    func phrase(_ count: Int) -> String { count == 1 ? singular : plural }
}

extension View {
    /// The multi-select chrome every list shares, laid out the way the system's
    /// own apps (Photos, Files, Mail) lay out theirs:
    ///
    /// - a **bottom toolbar** arrives, carrying the bulk actions and the count:
    ///   native toolbar items, so they get the system's Liquid Glass, grouping
    ///   and motion;
    /// - the navigation bar swaps to **Select All** on the leading side and
    ///   **Done** on the trailing side, hiding the back button meanwhile;
    /// - destructive bulk actions confirm in an alert.
    ///
    /// Screens therefore draw no selection chrome of their own: they show their
    /// normal toolbar items only while `selection.isSelecting` is false.
    ///
    /// - Parameter all: every row "Select All" should tick — the rows on screen,
    ///   after search.
    /// - Parameter deleteMessage: overrides the default warning copy for lists
    ///   whose delete cascades (e.g. removing a company drops its mails too).
    /// - Parameter onSend: when provided, a Send button appears in the toolbar
    ///   (used by lists whose items can be mailed).
    /// - Parameter confirmsDelete: when false, Delete runs `onDelete` immediately
    ///   with no alert — for reversible removals that offer an Undo instead.
    /// - Parameter deletableCount: how many of the selection can actually be
    ///   deleted, when that differs from the count (some rows are protected).
    ///   Drives the confirmation copy so it never promises more than it will do.
    /// - Parameter sendableCount: how many of the selection can actually be
    ///   mailed, when that differs from the count (invalid contacts can't).
    /// - Parameter bulkAction: the screen's own constructive bulk action, with its
    ///   own label so one slot can read "Favourite"/"Unfavourite" or "Mark
    ///   Invalid"/"Mark Valid" depending on what's selected.
    func selectionActions<ID: Hashable>(
        _ selection: ListSelection<ID>,
        all: [ID],
        noun: SelectionNoun,
        confirmingDelete: Binding<Bool> = .constant(false),
        deleteMessage: String? = nil,
        confirmsDelete: Bool = true,
        deletableCount: Int? = nil,
        sendableCount: Int? = nil,
        onSend: (() -> Void)? = nil,
        bulkAction: SelectionBulkAction? = nil,
        onDelete: (() -> Void)? = nil
    ) -> some View {
        modifier(SelectionActions(
            selection: selection,
            all: all,
            noun: noun,
            confirmingDelete: confirmingDelete,
            deleteMessage: deleteMessage,
            confirmsDelete: confirmsDelete,
            deletableCount: deletableCount,
            sendableCount: sendableCount,
            onSend: onSend,
            bulkAction: bulkAction,
            onDelete: onDelete
        ))
    }
}

/// A labelled bulk action for the selection toolbar, so one slot can present
/// itself as "Favourite"/"Unfavourite" or "Mark Invalid"/"Mark Valid" depending on
/// what's selected. `tint` colours it when the action carries a meaning of its
/// own — orange for ruling contacts out, green for putting them back.
struct SelectionBulkAction {
    let title: String
    let systemImage: String
    var tint: Color? = nil
    let action: () -> Void
}

/// Whether a list is in selection mode right now, for chrome that lives above
/// the screens: the send queue's shelf steps aside for the selection toolbar.
@Observable
final class SelectionChrome {
    var isSelecting = false
}

private struct SelectionActions<ID: Hashable>: ViewModifier {
    @Environment(SelectionChrome.self) private var chrome: SelectionChrome?
    let selection: ListSelection<ID>
    let all: [ID]
    let noun: SelectionNoun
    @Binding var confirmingDelete: Bool
    let deleteMessage: String?
    let confirmsDelete: Bool
    let deletableCount: Int?
    let sendableCount: Int?
    let onSend: (() -> Void)?
    let bulkAction: SelectionBulkAction?
    let onDelete: (() -> Void)?

    private var isSelecting: Bool { selection.isSelecting }
    private var count: Int { selection.count }

    /// What the delete will really remove.
    private var effectiveDeleteCount: Int { deletableCount ?? count }

    /// How many of the selection can actually be mailed.
    private var effectiveSendCount: Int { sendableCount ?? count }

    private var isAllSelected: Bool {
        !all.isEmpty && all.allSatisfy(selection.contains)
    }

    private var deleteTitle: String {
        let deletable = effectiveDeleteCount
        guard let deletableCount, deletableCount != count else {
            return "Delete \(deletable) \(noun.phrase(deletable))?"
        }
        return "Delete \(deletableCount) of \(count) \(noun.phrase(count))?"
    }

    func body(content: Content) -> some View {
        content
            .navigationBarBackButtonHidden(isSelecting)
            .onChange(of: isSelecting) { _, selecting in chrome?.isSelecting = selecting }
            // A screen that leaves mid-selection mustn't keep the shelf away.
            .onDisappear { if isSelecting { chrome?.isSelecting = false } }
            .toolbar {
                if isSelecting {
                    navigationItems
                    bottomItems
                }
            }
            // Every tick and untick of a row is a detent, felt through the count
            // rather than through each row separately.
            .sensoryFeedback(.selection, trigger: count)
            .uniformDeleteAlert(
                title: deleteTitle,
                message: deleteMessage ?? "This can't be undone.",
                isPresented: $confirmingDelete,
                onDelete: { onDelete?() }
            )
    }

    @ToolbarContentBuilder
    private var navigationItems: some ToolbarContent {
        // A list too long to take in one tap has no button for it.
        if !all.isEmpty {
            ToolbarItem(placement: .topBarLeading) {
                Button(isAllSelected ? "Deselect All" : "Select All") {
                    withAnimation(Theme.Motion.snappy) {
                        if isAllSelected {
                            selection.ids.subtract(all)
                        } else {
                            selection.ids.formUnion(all)
                        }
                    }
                }
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            DoneButton { selection.exit() }
        }
    }

    /// Bulk action on the leading edge, the count in the middle, Send and Delete
    /// trailing — the system groups adjacent items into one glass capsule, the
    /// way Photos pairs Share and Delete.
    @ToolbarContentBuilder
    private var bottomItems: some ToolbarContent {
        if let bulkAction {
            ToolbarItem(placement: .bottomBar) {
                Button(action: bulkAction.action) {
                    Label(bulkAction.title, systemImage: bulkAction.systemImage)
                        .labelStyle(.titleAndIcon)
                }
                .tint(bulkAction.tint ?? .clay)
                .disabled(count == 0)
            }
        }

        BottomBarStatus(text: count == 0
                        ? "Select \(noun.plural.capitalized)"
                        : "\(count) \(noun.phrase(count).capitalized)")

        if let onSend {
            ToolbarItem(placement: .bottomBar) {
                Button {
                    Haptics.press()
                    onSend()
                } label: {
                    Label("Send", systemImage: "paperplane")
                }
                .disabled(count == 0 || effectiveSendCount == 0)
            }
        }
        if let onDelete {
            ToolbarItem(placement: .bottomBar) {
                Button(role: .destructive) {
                    if confirmsDelete {
                        Haptics.warning()
                        confirmingDelete = true
                    } else {
                        Haptics.thud()
                        onDelete()
                    }
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                .tint(.danger)
                .disabled(count == 0 || effectiveDeleteCount == 0)
            }
        }
    }
}

/// A line of status in the middle of the bottom toolbar — "3 Companies",
/// "Select Contacts" — set as plain text between flexible spaces, with no glass
/// of its own, the way Photos shows "3 Photos Selected".
struct BottomBarStatus: ToolbarContent {
    let text: String

    var body: some ToolbarContent {
        ToolbarSpacer(.flexible, placement: .bottomBar)
        ToolbarItem(placement: .bottomBar) {
            Text(text)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.ink)
                .lineLimit(1)
                .contentTransition(.numericText())
                .animation(Theme.Motion.snappy, value: text)
        }
        .sharedBackgroundVisibility(.hidden)
        ToolbarSpacer(.flexible, placement: .bottomBar)
    }
}
