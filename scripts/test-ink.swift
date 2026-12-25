import SwiftUI

enum WidgetTheme { static let cornerRadius: CGFloat = 18 }

@main struct InkTests {
    static func main() {
        var ink = PriorityInk()
        let first = PriorityWave(origin: .topLeading, tint: .red, clearing: false)
        let second = PriorityWave(origin: .bottomTrailing, tint: .blue, clearing: false)
        ink.accept(first, now: 0)
        ink.accept(second, now: 1)
        precondition(ink.drops.count == 2 && ink.drops.first?.start == 0)
        precondition(ink.drops[0].opacity(at: 1, duration: 2) == 1)
        precondition(abs(ink.drops[0].opacity(at: 1.7, duration: 2) - 0.5) < 0.0001)
        precondition(ink.drops[1].opacity(at: 3, duration: 2) == 1)
        for tick in 1...40 {
            let duration = Double(tick) / 10
            let old = ink.drops[0]
            precondition(abs(old.opacity(at: 1 + duration * 0.35, duration: duration) - 0.5) < 0.0001)
            precondition(old.opacity(at: 1 + duration, duration: duration) == 0)
        }
        ink.accept(PriorityWave(origin: .center, tint: .blue, clearing: true), now: 2)
        precondition(ink.drops.allSatisfy { $0.opacity(at: 4, duration: 2) == 0 })
        for i in 0..<100 {
            ink.accept(i.isMultiple(of: 2) ? first : second, now: 5 + Double(i)/100)
            precondition(ink.drops.count <= 4 && ink.drops.filter { $0.released == nil }.count == 1)
        }
        ink.accept(first, now: 12)
        precondition(ink.drops.count == 2)
        print("PASS: ink overlap, smooth release, clear, 100 switches, expiry")
    }
}
