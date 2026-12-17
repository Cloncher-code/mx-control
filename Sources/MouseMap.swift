import SwiftUI

extension Part {
    // Coordinates in the original 600 × 518 schematic below.
    var points: (CGFloat,CGFloat,CGFloat,CGFloat) {
        switch self {
        case .left: return (296,118,104,72)
        case .right: return (371,111,486,51)
        case .main: return (351,147,505,140)
        case .mode: return (375,225,506,222)
        case .thumb: return (308,263,508,309)
        case .gesture: return (268,212,100,160)
        case .forward: return (279,254,99,235)
        case .back: return (288,295,98,310)
        case .panel: return (236,349,127,439)
        default: return (0,0,0,0)
        }
    }
}

struct MouseMap: View {
    @Binding var part: Part
    let finish: Finish
    let settings: Settings
    var body: some View {
        ZStack {
            MouseSchematic(light: finish == .white).frame(width:600,height:518)
                .shadow(color:.black.opacity(0.23),radius:13,y:14).accessibilityHidden(true)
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
                }.buttonStyle(.plain).help(hint).accessibilityLabel(hint).position(x:x,y:y)
                Button { part = item } label: {
                    Text(label).font(.system(size:13,weight:.medium))
                        .lineLimit(1).minimumScaleFactor(0.80)
                        .padding(.horizontal,13).padding(.vertical,8)
                        .foregroundStyle(chosen ? Color.black : Color.primary)
                        .background(chosen ? Color.mint : Color(nsColor:.controlBackgroundColor), in: Capsule())
                        .shadow(color:.black.opacity(0.12),radius:3,y:2)
                }.buttonStyle(.plain).frame(width:182).help(hint).accessibilityLabel(hint).position(x:lx,y:ly)
            }
        }.frame(width:600,height:518)
    }
}


private struct MouseSchematic: View {
    let light: Bool

    var body: some View {
        Canvas { context, _ in
            let shell = light ? Color(red: 0.88, green: 0.89, blue: 0.91)
                              : Color(red: 0.25, green: 0.28, blue: 0.32)
            let trim = light ? Color(red: 0.68, green: 0.72, blue: 0.77)
                              : Color(red: 0.13, green: 0.17, blue: 0.22)
            let line = light ? Color(red: 0.42, green: 0.47, blue: 0.54)
                              : Color(red: 0.48, green: 0.55, blue: 0.63)
            let outline = Path { p in
                p.move(to: CGPoint(x: 339, y: 58))
                p.addCurve(to: CGPoint(x: 422, y: 153), control1: CGPoint(x: 394, y: 55), control2: CGPoint(x: 417, y: 86))
                p.addCurve(to: CGPoint(x: 411, y: 390), control1: CGPoint(x: 434, y: 236), control2: CGPoint(x: 440, y: 323))
                p.addCurve(to: CGPoint(x: 267, y: 426), control1: CGPoint(x: 385, y: 438), control2: CGPoint(x: 325, y: 452))
                p.addCurve(to: CGPoint(x: 210, y: 326), control1: CGPoint(x: 222, y: 407), control2: CGPoint(x: 183, y: 369))
                p.addCurve(to: CGPoint(x: 245, y: 217), control1: CGPoint(x: 231, y: 290), control2: CGPoint(x: 245, y: 249))
                p.addCurve(to: CGPoint(x: 339, y: 58), control1: CGPoint(x: 244, y: 145), control2: CGPoint(x: 252, y: 64))
                p.closeSubpath()
            }
            context.fill(outline, with: .linearGradient(Gradient(colors: [shell, trim]), startPoint: CGPoint(x: 322, y: 92), endPoint: CGPoint(x: 354, y: 460)))
            context.stroke(outline, with: .color(line), lineWidth: 2)
            let seams = Path { p in
                p.move(to: CGPoint(x: 350, y: 60))
                p.addLine(to: CGPoint(x: 351, y: 123))
                p.move(to: CGPoint(x: 248, y: 185))
                p.addQuadCurve(to: CGPoint(x: 425, y: 176), control: CGPoint(x: 327, y: 204))
                p.move(to: CGPoint(x: 244, y: 318))
                p.addQuadCurve(to: CGPoint(x: 253, y: 402), control: CGPoint(x: 215, y: 348))
            }
            context.stroke(seams, with: .color(line), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            let controls = [
                CGRect(x: 339, y: 123, width: 24, height: 48),
                CGRect(x: 363, y: 214, width: 24, height: 22),
                CGRect(x: 297, y: 240, width: 23, height: 46),
                CGRect(x: 258, y: 202, width: 20, height: 20),
                CGRect(x: 269, y: 242, width: 20, height: 24),
                CGRect(x: 278, y: 283, width: 20, height: 24),
                CGRect(x: 220, y: 329, width: 32, height: 40)
            ]
            for rect in controls {
                let key = Path(roundedRect: rect, cornerRadius: 8)
                context.fill(key, with: .color(trim))
                context.stroke(key, with: .color(line), lineWidth: 1.5)
            }
        }
    }
}
