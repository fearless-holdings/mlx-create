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
