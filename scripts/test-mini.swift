import Foundation
@main struct MiniTest {
    static func main() {
        let size = CGSize(width: 256, height: 50)
        var intent = MiniEdgeIntent()
        let entry = CGPoint(x: 80, y: 2)
        intent.move(entry, size: size)
        precondition(intent.anchor == entry && !intent.faded)
        intent.move(CGPoint(x: 81, y: 25), size: size)
        intent.settle(at: entry)
        precondition(!intent.faded && intent.anchor == nil)
        for x in 50...180 {
            intent.move(CGPoint(x: x, y: 2), size: size)
            precondition(!intent.faded)
        }
        intent.settle(at: entry)
        precondition(!intent.faded)
        let last = intent.anchor!
        intent.move(CGPoint(x: last.x + 1, y: 3), size: size)
        intent.settle(at: last)
        precondition(intent.faded)
        intent.move(CGPoint(x: 180, y: 8), size: size)
        precondition(intent.faded)
        intent.move(CGPoint(x: 180, y: 11), size: size)
        precondition(!intent.faded)
        intent.move(CGPoint(x: 253, y: 25), size: size)
        precondition(intent.anchor != nil)
        intent.move(CGPoint(x: 230, y: 25), size: size)
        precondition(intent.anchor == nil)
        print("PASS crossing, edge travel, stale timer, dwell, jitter, button access")
        let original = CGRect(x: 100, y: 100, width: 360, height: 570)
        let mini = MiniModeLayoutEngine.miniFrame(fromNormalFrame: original)
        precondition(mini.width >= 256 && mini.height >= 50)
        precondition(mini.maxX == original.maxX && mini.maxY == original.maxY)
        let restored = MiniModeLayoutEngine.expandedFrame(fromMiniFrame: mini, savedNormalFrame: CodableRect(original), visibleFrame: CGRect(x: 0, y: 0, width: 1200, height: 900))
        precondition(restored == original)
        let tasks = ["低","High","中","紧急"].map {
            TaskItem(id: $0, title: $0, isDone: false, priority: $0, date: Date(), url: nil, syncStatus: .synced)
        }
        precondition(TaskSorting.sort(tasks).map { $0.id } == ["紧急","High","中","低"])
        var items = tasks
        items[0].relatedPageIDs = ["AB-CD", "other"]
        items[1].relatedPageIDs = ["other"]
        items[2].relatedPageIDs = ["abcd"]
        precondition(MiniRelay.next(after: items[0], in: items, projects: ["abcd"]) == items[2])
        items[2].isDone = true
        precondition(MiniRelay.next(after: items[0], in: items, projects: ["abcd"]) == items[1])
        precondition(MiniRelay.next(after: items[3], in: items, projects: []) == items[0])
        print("PASS relay, skip completed, wrap around")
        print("PASS mini size, upper-right anchor, expansion, mixed priority order")
    }
}
