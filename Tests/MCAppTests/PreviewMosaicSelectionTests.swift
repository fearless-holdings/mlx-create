import Foundation
import MCCatalog
import Testing

@testable import MCApp

/// The mosaic's dedupe (D66): entries sharing one image — as a dev catalog seeds — fill one slot, not two.
@Suite struct PreviewMosaicSelectionTests {
    private func preview(_ sha: String) -> PreviewImage {
        PreviewImage(url: URL(string: "https://previews.invalid/\(sha).png")!, sha256: sha, width: 100, height: 100)
    }

    @Test func sharedPicturesFillOneSlot() {
        let a = preview("aa")
        let b = preview("bb")
        let result = PreviewMosaicSelection.deduplicated([a, b, a, b, a])
        #expect(result == [a, b])
    }

    @Test func distinctPicturesKeepTheirOrder() {
        let all = ["aa", "bb", "cc"].map { preview($0) }
        #expect(PreviewMosaicSelection.deduplicated(all) == all)
        #expect(PreviewMosaicSelection.deduplicated([]).isEmpty)
    }
}

@Test func rotationCyclesThroughEveryPictureAndSlot() {
    var rotation = PreviewMosaicSelection.Rotation()
    var slots = [0, 1, 2, 3, 4, 5]
    var shown = Set(slots)
    var changedSlots = Set<Int>()
    for _ in 0..<16 {
        let next = rotation.next(slots: slots, imageCount: 8)
        #expect(next != nil)
        guard let next else { return }
        slots[next.slot] = next.image
        shown.insert(next.image)
        changedSlots.insert(next.slot)
    }
    #expect(shown == Set(0..<8))
    #expect(changedSlots == Set(0..<6))
    #expect(Set(slots).count == slots.count)
}

@Test func rotationContinuesAfterEveryPictureHasAppeared() {
    var rotation = PreviewMosaicSelection.Rotation()
    var slots = [0, 1, 2, 3, 4, 5]
    var replacements = 0
    for _ in 0..<40 {
        if let next = rotation.next(slots: slots, imageCount: 8) {
            slots[next.slot] = next.image
            replacements += 1
        }
    }
    #expect(replacements == 40)
}
