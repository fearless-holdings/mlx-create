import Foundation
import Testing

@testable import MCApp

/// The flattened paging index (D64): the next page triggers near the end of the newest-first order across day
/// sections, never on `indexPath.item` alone.
@Suite struct GalleryPagingTests {
    @Test func theGlobalIndexSumsEarlierSections() {
        // Two sections of 30 and 40: the first item of section 1 is global 30.
        let (global, total) = GalleryPaging.globalIndex(indexPath: IndexPath(item: 0, section: 1), sectionItemCounts: [30, 40])
        #expect(global == 30)
        #expect(total == 70)
    }

    @Test func pagingTriggersNearTheEndAcrossSections() {
        // 70 items in two sections, distance 12: global 58 is within 12 of the end, 57 is not.
        #expect(GalleryPaging.shouldLoadMore(global: 58, total: 70, hasMore: true))
        #expect(!GalleryPaging.shouldLoadMore(global: 57, total: 70, hasMore: true))
    }

    @Test func anItemLateInAnEarlySectionDoesNotTrigger() {
        // The last item of the FIRST of two sections is global 29 of 70 — far from the end even though its
        // indexPath.item is the section's last.
        let (global, total) = GalleryPaging.globalIndex(indexPath: IndexPath(item: 29, section: 0), sectionItemCounts: [30, 40])
        #expect(!GalleryPaging.shouldLoadMore(global: global, total: total, hasMore: true))
    }

    @Test func nothingTriggersWithoutMorePages() {
        #expect(!GalleryPaging.shouldLoadMore(global: 69, total: 70, hasMore: false))
        #expect(!GalleryPaging.shouldLoadMore(global: 0, total: 0, hasMore: true))
    }
}
