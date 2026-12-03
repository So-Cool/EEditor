import SwiftUI

/// An item or spell icon from game data, with a neutral placeholder while loading or if missing.
/// Takes the cache as a parameter:
/// it sits inside Table/List cells, which can be hosted without the environment.
struct IconImage: View {
    enum Kind: Hashable {
        case item(String)
        case spell(String)
    }

    let kind: Kind
    let images: ImageCache
    var size: CGFloat = 32
    @State private var image: CGImage?

    var body: some View {
        Group {
            if let image {
                // Pixel art: keep it crisp.
                Image(decorative: image, scale: 1).resizable().interpolation(.none).scaledToFit()
            } else {
                RoundedRectangle(cornerRadius: 4).fill(.quaternary)
            }
        }
        .frame(width: size, height: size)
        .task(id: kind) {
            image = switch kind {
            case let .item(resref): await images.itemIcon(resref)
            case let .spell(resref): await images.spellIcon(resref)
            }
        }
    }
}
