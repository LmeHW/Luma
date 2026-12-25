import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct MiniMemo: Codable, Identifiable {
    var id = UUID()
    let text: String
}

@MainActor final class MiniCapture: ObservableObject {
    static let shared = MiniCapture()
    @Published private(set) var notes: [MiniMemo] = []
    @Published var notice: String?
    private let file: URL
    private var readable = true
    private var expiry: Task<Void, Never>?
    private var sending = Set<UUID>()

    init(folder: URL = URL.applicationSupportDirectory.appendingPathComponent("NotionFloat")) {
        file = folder.appendingPathComponent("mini-memos.json")
        if FileManager.default.fileExists(atPath: file.path) {
            do { notes = try JSONDecoder().decode([MiniMemo].self, from: Data(contentsOf: file)) }
            catch { readable = false; show("备忘读取失败") }
        }
    }

    func show(_ text: String) {
        expiry?.cancel()
        notice = text
        expiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            self?.notice = nil
        }
    }

    @discardableResult private func save(_ items: [MiniMemo]) -> Bool {
        guard readable else { show("备忘不可写"); return false }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(items).write(to: file, options: .atomic)
            notes = items
            return true
        } catch { show("本机保存失败"); return false }
    }

    func remove(_ note: MiniMemo) {
        guard !sending.contains(note.id) else { return }
        save(notes.filter { $0.id != note.id })
    }

    func receive(_ value: String, todo: Bool, model: TodoListViewModel) {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { show("未读取到文字"); return }
        let note = MiniMemo(text: text)
        guard save([note] + notes) else { return }
        if todo { promote(note, model: model) } else { show("已存本机备忘") }
    }

    func promote(_ note: MiniMemo, model: TodoListViewModel) {
        guard note.text.utf16.count <= 2000 else { show("文字过长，已留在备忘"); return }
        guard !sending.contains(note.id) else { return }
        guard model.pendingTask == nil, sending.isEmpty else { show("正在创建，已留在备忘"); return }
        sending.insert(note.id)
        show("正在加入今天…")
        model.newTaskViewModel.quickAdd(title: note.text, priority: nil, date: Date()) { success in
            self.sending.remove(note.id)
            if success {
                if self.save(self.notes.filter { $0.id != note.id }) { self.show("已加入今天") }
            } else { self.show("未能确认，已留在备忘") }
        }
    }
}

struct MiniDrop: DropDelegate {
    @Binding var target: Bool?
    let receive: (String, Bool) -> Void
    static let types: [UTType] = [.url, .plainText]
    private func isTask(_ info: DropInfo) -> Bool {
        info.location.x < (MiniModeLayoutEngine.defaultMiniSize.width - 4) / 2
    }
    func dropEntered(info: DropInfo) { target = isTask(info) }
    func dropExited(info: DropInfo) { target = nil }
    func dropUpdated(info: DropInfo) -> DropProposal? {
        target = isTask(info)
        return DropProposal(operation: .copy)
    }
    func performDrop(info: DropInfo) -> Bool {
        target = nil
        let providers = info.itemProviders(for: Self.types)
        guard providers.count == 1, let provider = providers.first else { return false }
        let task = isTask(info)
        if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            provider.loadObject(ofClass: NSURL.self) { object, _ in
                let url = object as? URL
                let value = ["http","https"].contains(url?.scheme?.lowercased() ?? "") ? url?.absoluteString : nil
                DispatchQueue.main.async { receive(value ?? "", task) }
            }
        } else {
            provider.loadObject(ofClass: NSString.self) { object, _ in
                let value = object as? String ?? ""
                DispatchQueue.main.async { receive(value, task) }
            }
        }
        return true
    }
}

struct MiniCaptureMenu: View {
    @ObservedObject var capture: MiniCapture
    let model: TodoListViewModel
    var body: some View {
        Menu("本机备忘（\(capture.notes.count)）") {
            if capture.notes.isEmpty { Text("拖入文字或链接到右半边") }
            ForEach(capture.notes) { note in
                Menu(String(note.text.prefix(32))) {
                    Button("复制全文") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(note.text, forType: .string)
                    }
                    Button("转为今天的待办") { capture.promote(note, model: model) }
                    Button("删除备忘", role: .destructive) { capture.remove(note) }
                }
            }
        }
    }
}
