import SwiftUI

struct DPIScale: View {
    let value: Int
    let change: (Int) -> Void
    private func position(_ n: Int) -> CGFloat { CGFloat(DPI.position(n)) }
    var body: some View {
        GeometryReader { geo in
            let width = max(0, geo.size.width - 36)
            ZStack(alignment:.topLeading) {
                Capsule().fill(.secondary.opacity(0.24)).frame(width:width,height:5).offset(x:18,y:13)
                Capsule().fill(.tint).frame(width:width*position(value),height:5).offset(x:18,y:13)
                ForEach(DPI.marks,id:\.self) { mark in
                    let x = 18 + width * position(mark)
                    Circle().fill(Color(nsColor:.windowBackgroundColor)).frame(width:5,height:5).position(x:x,y:15.5)
                    Button(String(mark)) { change(mark) }.font(.system(size:11).monospacedDigit())
                        .buttonStyle(.plain).foregroundStyle(value == mark ? Color.primary : .secondary)
                        .frame(width:36,height:24).position(x:x,y:39)
                }
                Circle().fill(.white).shadow(color:.black.opacity(0.38),radius:2,y:1)
                    .frame(width:16,height:16).position(x:18 + width * position(value),y:15.5)
                Color.clear.frame(height:29).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance:0).onChanged { event in
                        guard width > 0 else { return }
                        if let value = DPI.target(fraction: Double((event.location.x-18)/width), width: Double(width)) {
                            change(value)
                        }
                    })
            }
        }.frame(height:55)
    }
}

struct ConnectionDot: View {
    let connected: Bool
    var body: some View {
        Circle().fill(connected ? Color.green : .secondary).frame(width: 9, height: 9)
            .accessibilityHidden(true)
    }
}
