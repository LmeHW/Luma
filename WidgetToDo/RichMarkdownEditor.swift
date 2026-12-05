import AppKit
import SwiftUI
import WebKit

@MainActor
final class RichMarkdownBridge: ObservableObject {
    @Published var ready = false
    weak var webView: WKWebView?
    func markdown() async throws -> String {
        guard ready, let webView else {
            throw NSError(domain: "LumaEditor", code: 1, userInfo: [NSLocalizedDescriptionKey: "正文编辑器正在准备，请稍后保存。"])
        }
        return try await withCheckedThrowingContinuation { continuation in
            webView.evaluateJavaScript("window.luma.getMarkdown()") { value, error in
                if let error { continuation.resume(throwing: error) }
                else if let text = value as? String { continuation.resume(returning: text) }
                else { continuation.resume(throwing: NSError(domain: "LumaEditor", code: 2, userInfo: [NSLocalizedDescriptionKey: "无法读取正文，草稿仍保留在编辑器中。"])) }
            }
        }
    }
}

struct RichMarkdownEditor: NSViewRepresentable {
    @Binding var markdown: String
    var editable: Bool
    @ObservedObject var bridge: RichMarkdownBridge
    var onEscape: (() -> Void)? = nil
    @Environment(\.colorScheme) private var colorScheme

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }
    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.add(context.coordinator, name: "lumaEditor")
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.setValue(false, forKey: "drawsBackground")
        view.navigationDelegate = context.coordinator
        bridge.webView = view
        context.coordinator.webView = view
        if let folder = Bundle.main.resourceURL?.appendingPathComponent("RichEditor"),
           FileManager.default.fileExists(atPath: folder.appendingPathComponent("index.html").path) {
            view.loadFileURL(folder.appendingPathComponent("index.html"), allowingReadAccessTo: folder)
        }
        return view
    }
    func updateNSView(_ nsView: WKWebView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.applyState()
    }
    static func dismantleNSView(_ nsView: WKWebView, coordinator: Coordinator) {
        nsView.configuration.userContentController.removeScriptMessageHandler(forName: "lumaEditor")
        nsView.navigationDelegate = nil
        nsView.stopLoading()
    }
    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var parent: RichMarkdownEditor
        weak var webView: WKWebView?
        private var lastSentMarkdown: String?
        private var lastDark: Bool?
        private var lastEditable: Bool?
        init(parent: RichMarkdownEditor) { self.parent = parent }
        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, let body = message.body as? [String: Any] else { return }
            if body["type"] as? String == "ready" {
                parent.bridge.ready = true
                applyState()
            } else if body["type"] as? String == "change", let markdown = body["markdown"] as? String {
                lastSentMarkdown = markdown
                parent.markdown = markdown
            } else if body["type"] as? String == "escape" {
                parent.onEscape?()
            }
        }
        func applyState() {
            guard parent.bridge.ready, let webView else { return }
            let dark = parent.colorScheme == .dark
            guard parent.markdown != lastSentMarkdown || dark != lastDark || parent.editable != lastEditable else { return }
            let state: [String: Any] = ["markdown": parent.markdown, "dark": dark, "editable": parent.editable]
            guard let data = try? JSONSerialization.data(withJSONObject: state), let json = String(data: data, encoding: .utf8) else { return }
            lastSentMarkdown = parent.markdown; lastDark = dark; lastEditable = parent.editable
            webView.evaluateJavaScript("window.luma.setState(\(json))", completionHandler: nil)
        }
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            // The editor is entirely local; pasted links never navigate away from the draft.
            let initialFile = navigationAction.request.url?.isFileURL == true && navigationAction.navigationType == .other
            decisionHandler(initialFile ? .allow : .cancel)
        }
    }
}
