import AppKit
import PDFKit
import UniformTypeIdentifiers

/// PDF 내보내기와 프린트. 둘 다 엔진이 편집 중인 내용 그대로 만든 PDF 를 쓴다.
enum DocumentActions {
    static func exportPDF(_ editor: DocumentEditor) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "\(editor.displayName).pdf"
        panel.message = "PDF로 내보낼 위치를 고르세요."

        let completion: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let destination = panel.url else { return }
            Task { @MainActor in
                do {
                    let pdf = try await editor.makePDF()
                    if FileManager.default.fileExists(atPath: destination.path) {
                        try FileManager.default.removeItem(at: destination)
                    }
                    try FileManager.default.moveItem(at: pdf, to: destination)
                } catch {
                    showError(error, title: "PDF로 내보내지 못했어요")
                }
            }
        }
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: completion)
        } else {
            completion(panel.runModal())
        }
    }

    static func print(_ editor: DocumentEditor) {
        let window = NSApp.keyWindow
        Task { @MainActor in
            do {
                let url = try await editor.makePDF()
                guard let pdf = PDFDocument(url: url),
                      let operation = pdf.printOperation(for: NSPrintInfo.shared, scalingMode: .pageScaleDownToFit,
                                                         autoRotate: true)
                else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                operation.jobTitle = editor.displayName
                if let window {
                    operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
                } else {
                    operation.run()
                }
            } catch {
                showError(error, title: "프린트하지 못했어요")
            }
        }
    }

    private static func showError(_ error: Error, title: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        if let window = NSApp.keyWindow {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }
}
