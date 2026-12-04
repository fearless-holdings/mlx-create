import AppKit
import MCLibrary
import SwiftUI

/// How an edition adds LoRA sources beyond the LoRAs folder the user maintains (D69). Every member defaults to nothing:
/// the community edition scans `Models/LoRAs/`, lists every file that fits, and offers no import, drag-and-drop,
/// rename, notes or delete.
@MainActor
public struct LoRAHooks {
    /// How the library store treats the LoRAs folder. `AppModel.start()` applies it before the first scan.
    /// Core: ``LoRAFolderOptions/standard`` (scan on, scanned rows listed).
    public var folderOptions = LoRAFolderOptions.standard

    /// Extra tabs of the LoRA sheet. With none the sheet shows the library list alone, with no tab picker. Core: none.
    public var sheetTabs: [LoRASheetTab] = []

    /// Where the library list's segment sits among ``sheetTabs`` (0 puts it first; past the end puts it last). Core: 0.
    public var listTabPosition = 0

    /// The library list's segment title when there are tabs. Nil uses "Your" and the edition's plural, for example
    /// "Your LoRAs". Core: nil.
    public var listTabTitle: String?

    /// The tab the sheet opens on, by ``LoRASheetTab/id``. Nil, or an id no tab has, opens the library list. Asked once
    /// each time the sheet opens. Core: nil.
    public var initialSheetTab: (@MainActor () -> String?)?

    /// Controls at the trailing end of the library list's toolbar, for example an Import… button. Core: nil.
    public var listToolbar: (@MainActor (LoRASheetContext) -> AnyView)?

    /// Replaces the empty library's content (its title, copy and actions). Core: nil, which shows the LoRAs-folder copy
    /// and a Show LoRAs Folder button.
    public var emptyState: (@MainActor (LoRASheetContext) -> AnyView)?

    /// Content at the trailing edge of a library row, before Add: for example a "Just added" badge. Core: nil.
    public var rowAccessory: (@MainActor (LoRALibraryItem) -> AnyView)?

    /// Replaces the selected LoRA's detail pane, for example with rename, trigger words, notes, delete and a source
    /// section. Core: nil, which shows the LoRA's facts and Show in Finder.
    public var detail: (@MainActor (LoRALibraryItem, LoRASheetContext) -> AnyView)?

    /// Content above the library list, for example an import's progress or summary. Core: nil.
    public var listHeader: (@MainActor (LoRASheetContext) -> AnyView)?

    /// Files dropped on the composer or on the LoRA sheet. Returns whether the drop is taken. Core: nil, so neither
    /// accepts file drops.
    public var fileDrop: (@MainActor ([NSItemProvider]) -> Bool)?

    /// Content in the composer's LoRA section, above its notices: for example an import's progress. Core: nil.
    public var composerStatus: (@MainActor () -> AnyView)?

    /// Runs when the LoRA sheet closes. Core: nil.
    public var sheetClosed: (@MainActor () -> Void)?

    /// Example prompts the LoRA's creator published, by LoRA id, which Enhance writes in the style of (R8, R9). Core:
    /// nil, so Enhance sees each LoRA's name and trigger words only.
    public var examplePrompts: (@MainActor (_ loraID: String) async -> [String])?

    public init() {}
}

/// One extra tab of the LoRA sheet (D69).
@MainActor
public struct LoRASheetTab: Identifiable {
    /// Stable id, for ``LoRAHooks/initialSheetTab`` and ``LoRASheetContext/showTab``.
    public var id: String
    /// The segment title.
    public var title: String
    public var content: @MainActor (LoRASheetContext) -> AnyView

    public init(id: String, title: String, content: @escaping @MainActor (LoRASheetContext) -> AnyView) {
        self.id = id
        self.title = title
        self.content = content
    }
}

/// What the LoRA sheet lets hook content do (D69).
@MainActor
public struct LoRASheetContext {
    /// Shows the tab with this id, or the library list for nil.
    public var showTab: @MainActor (String?) -> Void
    /// Shows a short line in the library list's footer, or clears it with nil.
    public var showMessage: @MainActor (String?) -> Void
    /// Clears the library list's selection, for example after a delete.
    public var clearSelection: @MainActor () -> Void
    /// Whether the library list is the tab on screen.
    public var showsLibraryList: Bool

    public init(
        showTab: @escaping @MainActor (String?) -> Void, showMessage: @escaping @MainActor (String?) -> Void,
        clearSelection: @escaping @MainActor () -> Void, showsLibraryList: Bool
    ) {
        self.showTab = showTab
        self.showMessage = showMessage
        self.clearSelection = clearSelection
        self.showsLibraryList = showsLibraryList
    }
}
