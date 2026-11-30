import AppKit

/// CSS auto-fill keeps empty columns at the end; AppKit flow layout justifies
/// incomplete rows and redistributes the rounding remainder into their gaps.
final class HostGridFlowLayout: NSCollectionViewFlowLayout {
    private func leading(_ attributes: NSCollectionViewLayoutAttributes) -> NSCollectionViewLayoutAttributes {
        guard attributes.representedElementCategory == .item,
              let indexPath = attributes.indexPath,
              let collectionView,
              let result = attributes.copy() as? NSCollectionViewLayoutAttributes else { return attributes }
        let viewport = collectionView.enclosingScrollView?.contentView.bounds.width ?? collectionView.bounds.width
        let available = max(0, viewport-sectionInset.left-sectionInset.right)
        let stride = itemSize.width+minimumInteritemSpacing
        let columns = max(1, Int(floor((available+minimumInteritemSpacing)/max(1, stride)+0.000001)))
        result.frame.origin.x = sectionInset.left+CGFloat(indexPath.item%columns)*stride
        return result
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> NSCollectionViewLayoutAttributes? {
        super.layoutAttributesForItem(at: indexPath).map(leading)
    }

    override func layoutAttributesForElements(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] {
        // Query the complete row before shifting items. A partial redraw or hit
        // test must find a card even if AppKit originally placed it farther right.
        let width = collectionView?.bounds.width ?? rect.maxX
        let row = NSRect(x: 0, y: rect.minY, width: max(width, rect.maxX), height: rect.height)
        return super.layoutAttributesForElements(in: row).map(leading).filter { $0.frame.intersects(rect) }
    }
}
