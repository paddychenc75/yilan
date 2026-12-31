import SwiftUI

/// 环幕与悬影共用的展位快照。照片从侧面来到中央，沿用已经显示的图，直至同一文件的大图到达。
struct PrintRoll: Equatable {
    struct Card: Identifiable, Equatable {
        struct ID: Hashable {
            let url: URL
            let position: Int
        }
        let item: MediaItem
        let side: Int
        let id: ID
        let rotation: Int
        var image: CGImage?

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.id == rhs.id && lhs.item == rhs.item && lhs.side == rhs.side
                && lhs.rotation == rhs.rotation && lhs.image === rhs.image
        }
    }

    private(set) var cards: [Card] = []
    var front: Card? { cards.first { $0.side == 0 } }

    /// 以本轮经过的展位编号区分两张循环的左右副本。三张循环时，绕回另一端
    /// 的照片获得新展位，不从左侧穿过中央飞到右侧。
    private func position(of item: MediaItem, direction: Int) -> Int {
        guard let front else { return 0 }
        if item.url == front.item.url { return front.id.position }
        let hits = cards.filter { $0.item == item }
        if let previous = hits.first(where: { $0.side == direction }) ?? hits.first {
            return previous.id.position
        }
        return front.id.position + 3
    }

    func updating(slots: [BrowserModel.PrintSlot], direction: Int, image: CGImage?, rotation: Int,
                  preview: (MediaItem) -> CGImage?) -> Self {
        guard let current = slots.first(where: { $0.side == 0 })?.item else { return Self() }
        let position = position(of: current, direction: direction)
        func retained(_ item: MediaItem) -> CGImage? { cards.first { $0.item == item }?.image }
        // 缩略图缓存可能已经腾空。中央没有可用的新图前，保留上一帧的完整展墙。
        guard let center = image ?? retained(current) ?? preview(current) else { return self }
        let next = slots.map { slot in
            let front = slot.side == 0
            let bitmap = front ? center : preview(slot.item) ?? retained(slot.item)
            return Card(item: slot.item, side: slot.side,
                        id: .init(url: slot.item.url, position: position + slot.side),
                        rotation: front ? rotation : 0, image: bitmap)
        }
        return Self(cards: next)
    }

    mutating func install(_ image: CGImage, for item: MediaItem) {
        for index in cards.indices where cards[index].item == item && cards[index].side != 0 && cards[index].image !== image {
            cards[index].image = image
        }
    }
}
