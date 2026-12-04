import AppKit
import SwiftUI

// Design tokens for every MCApp view and every edition view built on it (docs/design-audit/specs/V01, D69). A view takes
// its spacing, radii, type and colour from here; a literal number or colour in a view is a review finding. Values are
// macOS points.

/// Spacing: the gap between two things, or an inset.
public enum MCSpacing {
    /// A title and its subtitle line.
    public static let hairline: CGFloat = 2
    /// A label and its caption; the inside of a badge.
    public static let tight: CGFloat = 4
    /// A symbol and its text; the vertical padding of a list row.
    public static let compact: CGFloat = 6
    /// Related controls in one row.
    public static let regular: CGFloat = 8
    /// Groups inside a panel; the panel's inset.
    public static let group: CGFloat = 12
    /// Card insets; sheet header insets; the canvas inset.
    public static let section: CGFloat = 16
    /// Sheet content inset.
    public static let sheet: CGFloat = 20
    /// Empty-state inset, and the content inset of single-purpose sheets.
    public static let emptyState: CGFloat = 24
}

/// Corner radii. Badges use `Capsule()`.
public enum MCRadius {
    /// Text editors, fields and thumbnails up to 64 pt.
    public static let field: CGFloat = 6
    /// Cards, banners, gallery tiles and queue cells.
    public static let card: CGFloat = 10
    /// Floating panels over content, like the Chat container (D54).
    public static let panel: CGFloat = 14
}

public enum MCStroke {
    /// The ring of a selected tile or cell, and the drop-target ring.
    public static let selection: CGFloat = 3
    /// A field's outline.
    public static let hairline: CGFloat = 1
    /// The making placeholder's progress ring.
    public static let makingRing: CGFloat = 3.5
}

public enum MCSize {
    public static let emptyStateSymbol: CGFloat = 44
    public static let civitaiThumbnail: CGFloat = 64
    public static let tileMenuButton: CGFloat = 24
    /// The smallest hit area a button may offer, whatever its glyph's size (P04, P05).
    public static let minHitTarget: CGFloat = 28
    /// Name and confirmation sheets.
    /// The share of the window a list sheet (an edition's models window, the LoRA library) targets (N2-5).
    public static let sheetWindowFraction: CGFloat = 0.7
    public static let sheetNarrow: CGFloat = 360
    /// License, enhancer and other single-purpose sheets.
    public static let sheetStandard: CGFloat = 500
    public static let emptyStateMaxWidth: CGFloat = 520
    /// The Chat container's width (D54, R2: "about 700 pt").
    public static let chatContainerWidth: CGFloat = 700

    /// Height of a result strip thumbnail in the conversation (D62).
    public static let chatResultThumbHeight: CGFloat = 72
    /// The width of the result strip's overflow chip.
    public static let chatResultOverflowWidth: CGFloat = 44
    /// The fraction of the window's height an unfurled conversation takes (D54, R3: "two thirds").
    public static let chatUnfurledFraction: CGFloat = 2.0 / 3.0
    /// The tallest a license text inside a chat download card grows (KTD15).
    public static let chatLicenseTextHeight: CGFloat = 120
    /// The Chat setup screen's content column (D60).
    public static let chatSetupMaxWidth: CGFloat = 520
    /// The Chat setup screen's hero symbol.
    public static let chatSetupSymbol: CGFloat = 56
    /// The tallest a license summary grows inside a Settings list row.
    public static let licenseSummaryHeight: CGFloat = 120
    /// The gap between the making ring's backing disc and its stroke.
    public static let makingRingInset: CGFloat = 2.5
}

/// Shadows. Panels floating over content use `panel*`; the image on the studio backdrop uses `image*`;
/// nothing else casts one.
public enum MCShadow {
    /// The Chat container's shadow radius.
    public static let panelRadius: CGFloat = 16
    /// The Chat container's shadow offset.
    public static let panelY: CGFloat = 6
    /// The Chat container's shadow opacity.
    public static let panelOpacity: Double = 0.18
    /// The shadow lifting an image off the ``MCTone/studio`` backdrop: radius.
    public static let imageRadius: CGFloat = 24
    /// The image shadow's offset.
    public static let imageY: CGFloat = 8
    /// The image shadow's opacity in dark mode.
    public static let imageOpacityDark: Double = 0.25
    /// The image shadow's opacity in light mode.
    public static let imageOpacityLight: Double = 0.15
}

/// Type styles. macOS sizes: body 13, callout 12, headline 13 bold, title2 17, caption 10.
extension Font {
    /// Sheet titles and empty-state titles.
    public static let mcSheetTitle = Font.title2.bold()
    /// Row titles and section titles.
    public static let mcRowTitle = Font.headline
    /// Prompts, messages and error text.
    public static let mcBody = Font.body
    /// Status lines, reasons and explanations: anything the user must read to act.
    public static let mcSupporting = Font.callout
    /// Sizes, counts and dates only. Never a reason, a status or an error.
    public static let mcMetadata = Font.caption
    /// File paths and other identifiers shown as metadata.
    public static let mcMetadataMonospaced = Font.caption.monospaced()
    /// Badge text.
    public static let mcBadge = Font.caption.weight(.semibold)
}

/// Semantic colours. Text uses `.primary` for anything essential and `.secondary` only for supplementary metadata;
/// the tones below colour SF Symbols, fills, shadows and rings, never text (V02).
public enum MCTone {
    public static let critical = Color.red
    public static let warning = Color.orange
    public static let success = Color.green
    public static let selection = Color.accentColor
    public static let cardFill = HierarchicalShapeStyle.quaternary
    public static let separator = Color(nsColor: .separatorColor)
    public static let textBackground = Color(nsColor: .textBackgroundColor)
    public static let controlBackground = Color(nsColor: .controlBackgroundColor)
    /// The colour every image shadow uses; its strength lives in ``MCShadow``'s opacity tokens.
    public static let imageShadow = Color.black
    /// The neutral "studio" backdrop behind the canvas and the large view (N2-4): it stays out of the picture's way.
    public static let studio = Color(
        nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(white: 0.11, alpha: 1)
                : NSColor(white: 0.94, alpha: 1)
        }
    )
    /// The 1 pt halo just outside the selection ring (N2-1): Safelight alone reads 1.78:1 against the dark
    /// sidebar material, so the ring carries a contrasting edge that keeps the whole outline >= 3:1.
    public static let selectionHalo = Color(
        nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(white: 1, alpha: 0.9)
                : NSColor(white: 0, alpha: 0.55)
        })
    /// The opacity of the making ring's unfinished track.
    public static let ringTrackOpacity: Double = 0.18
    /// The backing disc behind the making ring (W2): Safelight against the bare card fill measures under 3:1, so
    /// the ring sits on a light or dark disc the arc always clears (D62).
    public static let ringBacking = Color(
        nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(white: 0, alpha: 0.55)
                : NSColor(white: 1, alpha: 0.9)
        })
}

extension View {
    /// The selected-tile or queue-cell ring (N2-1): the accent ring plus a 1 pt halo flush outside it, so the
    /// outline keeps >= 3:1 against the column background in both appearances.
    public func mcSelectionRing(_ isSelected: Bool, cornerRadius: CGFloat = MCRadius.card) -> some View {
        overlay(
            RoundedRectangle(cornerRadius: cornerRadius)
                .stroke(isSelected ? MCTone.selection : Color.clear, lineWidth: MCStroke.selection)
        )
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius)
                .inset(by: -(MCStroke.selection / 2 + MCStroke.hairline / 2))
                .stroke(isSelected ? MCTone.selectionHalo : Color.clear, lineWidth: MCStroke.hairline)
        )
    }
}
