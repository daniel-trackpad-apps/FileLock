import Cocoa
import Quartz
import AVKit
import PDFKit
import UniformTypeIdentifiers

/// Quick Look (Space) for a locked file: asks the app for Touch ID and decryption, then shows the content
class PreviewViewController: NSViewController, QLPreviewingController {
    private var requestID: String?
    private var player: AVPlayer?

    private var groupURL: URL? {
        guard let g = Bundle.main.object(forInfoDictionaryKey: "FLAppGroup") as? String else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: g)
    }

    override var nibName: NSNib.Name? { nil }

    override func loadView() {
        let v = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        v.wantsLayer = true
        view = v
    }

    func preparePreviewOfFile(at url: URL, completionHandler handler: @escaping (Error?) -> Void) {
        let fm = FileManager.default
        guard let g = groupURL else {
            showLocked("Can’t connect to the “File Lock” app.")
            handler(nil)
            return
        }
        let id = UUID().uuidString
        requestID = id
        let reqDir = g.appendingPathComponent("requests", isDirectory: true)
        let tmp = reqDir.appendingPathComponent(".\(id).tmp")
        let req = reqDir.appendingPathComponent("\(id).req")
        do {
            try fm.createDirectory(at: reqDir, withIntermediateDirectories: true)
            let d = try JSONSerialization.data(withJSONObject: ["path": url.path])
            try d.write(to: tmp)
            try fm.moveItem(at: tmp, to: req)
        } catch {
            showLocked("Sending the request failed.")
            handler(nil)
            return
        }
        showWaiting()
        let ready = g.appendingPathComponent("previews/\(id).ready")
        DispatchQueue.global().async {
            let deadline = Date().addingTimeInterval(120)
            while Date() < deadline {
                if let d = try? Data(contentsOf: ready),
                   let obj = try? JSONSerialization.jsonObject(with: d) as? [String: String] {
                    DispatchQueue.main.async {
                        if obj["status"] == "ok", let p = obj["path"] {
                            self.show(URL(fileURLWithPath: p))
                        } else if obj["status"] == "denied" {
                            self.showLocked("Not verified – the file stays locked.")
                        } else {
                            self.showLocked(obj["message"] ?? "Error opening the file.")
                        }
                        handler(nil)
                    }
                    return
                }
                Thread.sleep(forTimeInterval: 0.15)
            }
            DispatchQueue.main.async {
                self.showLocked("The “File Lock” app isn’t responding. Make sure it’s running.")
                handler(nil)
            }
        }
    }

    // MARK: Views

    private func place(_ v: NSView) {
        view.subviews.forEach { $0.removeFromSuperview() }
        v.frame = view.bounds
        v.autoresizingMask = [.width, .height]
        view.addSubview(v)
    }

    private func show(_ u: URL) {
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: u.path, isDirectory: &isDir)
        let type = UTType(filenameExtension: u.pathExtension)

        if isDir.boolValue {
            place(folderView(u))
            return
        }
        if let t = type, t.conforms(to: .image), let img = NSImage(contentsOf: u) {
            let iv = NSImageView()
            iv.image = img
            iv.imageScaling = .scaleProportionallyUpOrDown
            place(iv)
            preferredContentSize = fit(img.size)
            return
        }
        if let t = type, t.conforms(to: .audiovisualContent) {
            let pv = AVPlayerView()
            let p = AVPlayer(url: u)
            pv.player = p
            pv.controlsStyle = .floating
            player = p
            place(pv)
            p.play()
            return
        }
        if let t = type, t.conforms(to: .pdf), let doc = PDFDocument(url: u) {
            let pv = PDFView()
            pv.document = doc
            pv.autoScales = true
            place(pv)
            return
        }
        if let qv = QLPreviewView(frame: view.bounds, style: .normal) {
            qv.autostarts = true
            qv.previewItem = u as NSURL
            place(qv)
            return
        }
        showLocked("No preview for this file type. Double-click to open it.")
    }

    private func fit(_ s: NSSize) -> NSSize {
        guard s.width > 0, s.height > 0 else { return NSSize(width: 800, height: 600) }
        let scale = min(1, min(1200 / s.width, 900 / s.height))
        return NSSize(width: s.width * scale, height: s.height * scale)
    }

    private func folderView(_ u: URL) -> NSView {
        let fm = FileManager.default
        var names = (try? fm.contentsOfDirectory(atPath: u.path))?.filter { !$0.hasPrefix(".") } ?? []
        names.sort { $0.localizedStandardCompare($1) == .orderedAscending }
        let shown = names.prefix(500).map { name -> String in
            var d: ObjCBool = false
            fm.fileExists(atPath: u.appendingPathComponent(name).path, isDirectory: &d)
            return (d.boolValue ? "📁 " : "📄 ") + name
        }
        let header = "📁 \(u.lastPathComponent) — \(names.count) items\n\n"
        let scroll = NSTextView.scrollableTextView()
        if let tv = scroll.documentView as? NSTextView {
            tv.isEditable = false
            tv.font = NSFont.systemFont(ofSize: 14)
            tv.string = header + shown.joined(separator: "\n")
            tv.alignment = .left
            tv.baseWritingDirection = .leftToRight
            tv.textContainerInset = NSSize(width: 16, height: 16)
        }
        return scroll
    }

    private func messageView(symbol: String, _ text: String) -> NSView {
        let img = NSImageView()
        img.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 64, weight: .regular))
        img.contentTintColor = .secondaryLabelColor
        let label = NSTextField(wrappingLabelWithString: text)
        label.alignment = .center
        label.font = NSFont.systemFont(ofSize: 15)
        label.textColor = .secondaryLabelColor
        let stack = NSStackView(views: [img, label])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        let holder = NSView()
        holder.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: holder.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: holder.centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualTo: holder.widthAnchor, constant: -40),
        ])
        return holder
    }

    private func showWaiting() { place(messageView(symbol: "touchid", "Verify with Touch ID to preview the file")) }
    private func showLocked(_ msg: String) {
        preferredContentSize = NSSize(width: 520, height: 380)
        place(messageView(symbol: "lock.fill", msg))
    }

    deinit {
        player?.pause()
        if let id = requestID, let g = groupURL {
            FileManager.default.createFile(atPath: g.appendingPathComponent("previews/\(id).release").path, contents: Data())
        }
    }
}
