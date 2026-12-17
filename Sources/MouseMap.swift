import SwiftUI
import ImageIO

extension Part {
    // The image takes 408 × 408 points, with its top-left at (110, 52).
    // First pair: measured control position in the 1254 × 1254 render.
    // Second pair: caption position in the enclosing 600 × 518 preview.
    var points: (CGFloat,CGFloat,CGFloat,CGFloat) {
        let coords: (CGFloat,CGFloat,CGFloat,CGFloat)
        switch self {
        case .left:    coords = (441, 320, 104, 83)
        case .right:   coords = (747, 250, 486, 66)
        case .main:    coords = (621, 238, 505, 157)
        case .mode:    coords = (759, 448, 506, 225)
        case .thumb:   coords = (593, 619, 508, 319)
        case .gesture: coords = (401, 489, 100, 177)
        case .forward: coords = (469, 602,  99, 254)
        case .back:    coords = (540, 720,  99, 332)
        case .panel:   coords = (365, 838, 127, 443)
        default: return (0,0,0,0)
        }
        let (x,y,lx,ly) = coords
        let scale = MouseArtwork.side / 1254
        return (MouseArtwork.origin.x + x * scale, MouseArtwork.origin.y + y * scale, lx, ly)
    }
}

struct MouseMap: View {
    @Binding var part: Part
    let finish: Finish
    let settings: Settings
    @StateObject private var artwork = MouseArtwork()
    var body: some View {
        ZStack {
            if let image = artwork.image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .colorMultiply(finish == .white ? .white : Color(red: 0.53, green: 0.58, blue: 0.62))
                    .frame(width: MouseArtwork.side, height: MouseArtwork.side)
                    .shadow(color: .black.opacity(0.29), radius: 11, y: 10)
                    .position(x: MouseArtwork.origin.x + MouseArtwork.side / 2,
                              y: MouseArtwork.origin.y + MouseArtwork.side / 2)
                    .accessibilityHidden(true)
            }
            ForEach(Part.allCases.filter { $0 != .sensor && $0 != .pad },id:\.self) { item in
                let (x,y,lx,ly) = item.points
                let label = item.mapTitle(settings)
                let hint = label == item.rawValue ? label : "\(item.rawValue): \(label)"
                let chosen = part == item
                let ink = chosen ? Color.teal : Color.gray
                Path { p in
                    p.move(to: .init(x:x,y:y))
                    p.addLine(to: .init(x:x + (lx < x ? -1 : 1) * abs(ly-y),y:ly))
                    p.addLine(to: .init(x:lx,y:ly))
                }.stroke(ink,style:StrokeStyle(lineWidth:chosen ? 2 : 1,lineJoin:.round)).allowsHitTesting(false)
                Button { part = item } label: {
                    Circle().fill(chosen ? Color.mint : .white).frame(width:11,height:11)
                        .overlay(Circle().stroke(.black.opacity(0.44),lineWidth:1))
                        .background(Circle().fill(chosen ? Color.mint.opacity(0.32) : .clear).frame(width:20,height:20))
                        .frame(width:28,height:32).contentShape(Rectangle())
                }.buttonStyle(.plain).help(hint).accessibilityHidden(true).position(x:x,y:y)
                Button { part = item } label: {
                    Text(label).font(.system(size:13,weight:.medium))
                        .lineLimit(1).minimumScaleFactor(0.80)
                        .padding(.horizontal,13).padding(.vertical,8)
                        .foregroundStyle(chosen ? Color.black : Color.primary)
                        .background(chosen ? Color.mint : Color(nsColor:.controlBackgroundColor), in: Capsule())
                        .shadow(color:.black.opacity(0.12),radius:3,y:2)
                }.buttonStyle(.plain).frame(width:182).help(hint).accessibilityLabel(hint)
                    .accessibilityAddTraits(chosen ? .isSelected : []).position(x:lx,y:ly)
            }
        }.frame(width:600,height:518)
    }
}


private final class MouseArtwork: ObservableObject {
    static let side: CGFloat = 408
    static let origin = CGPoint(x: 110, y: 52)
    let image: NSImage?

    init() {
        // Decode to Retina preview size and keep it only with this view.
        guard let url = Bundle.main.url(forResource: "MouseRender", withExtension: "png"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 816
              ] as CFDictionary) else { image = nil; return }
        image = NSImage(cgImage: cgImage, size: NSSize(width: Self.side, height: Self.side))
    }
}
