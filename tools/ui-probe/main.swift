import AppKit
import ScreenCaptureKit
import SwiftUI

// 앱의 문서 창을 화면 밖에 띄우고 실제 마우스·키 이벤트를 보내 편집을 확인한다.
// 사용법: uiprobe <그림 폴더> <edit | keys | clipboard | saving | panels | shape | list | style | 문서 경로> (run.sh 가 갈래마다 따로 띄워 동시에 돌린다)

setvbuf(stdout, nil, _IONBF, 0)
let pictures = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let section = CommandLine.arguments[2]
/// UIPROBE_DARK=1 이면 어두운 모드로 그린다.
let appearance = NSAppearance(named: ProcessInfo.processInfo.environment["UIPROBE_DARK"] == nil ? .aqua : .darkAqua)

var failures = 0
func check(_ label: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
    if !ok { failures += 1 }
    print(ok ? "✅" : "❌", label, ok ? "" : detail())
}

/// 화면 밖 문서 창 하나.
final class Stage {
    let window: NSWindow
    let document: HWPDocument
    /// 편집기는 실행 취소 관리자를 약하게 잡으므로 여기서 들고 있는다.
    let undo = UndoManager()

    var editor: DocumentEditor { document.editor! }
    var pages: PagesView { editor.canvas! }
    var container: CanvasContainerView { pages.container! }

    init(data: Data = Data(), size: CGSize = CGSize(width: 1000, height: 760)) async {
        document = HWPDocument(data: data, format: DocumentFormat.sniff(data))
        window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -6000, y: -6000), size: size),
                          styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        window.contentView = NSHostingView(rootView: ContentView(document: document, fileURL: nil))
        document.openEditorIfNeeded(undoManager: undo, displayName: "시험")
        window.orderBack(nil)
        // 앱에서는 이벤트마다 실행 취소 묶음이 닫힌다. 여기서는 입력 하나를 한 묶음으로 직접 묶는다.
        undo.groupsByEvent = false
        for _ in 0..<200 where !(document.editor?.isReady == true && document.editor?.canvas?.window != nil) {
            try? await Task.sleep(for: .milliseconds(50))
        }
        await settle()
        editor.pasteboard = NSPasteboard(name: NSPasteboard.Name("ssgi-ui-probe-\(ProcessInfo.processInfo.processIdentifier)"))
        window.makeFirstResponder(pages)
        await settle()
    }

    /// 보낸 편집과 다시 그리기가 끝나기를 기다린다.
    func settle() async {
        // 몰아서 친 글처럼 편집이 여럿 쌓였으면 엔진이 모두 따라올 때까지 기다린다.
        for _ in 0..<300 where !editor.isSettled { try? await Task.sleep(for: .milliseconds(10)) }
        for _ in 0..<3 {
            _ = try? await EngineThread.shared.run { 0 }
            try? await Task.sleep(for: .milliseconds(60))
        }
        // 창 환경이 바뀌면 화면이 실행 취소 관리자를 다시 넣으므로 단계마다 시험용으로 맞춘다.
        if editor.undoManager !== undo { editor.undoManager = undo }
    }

    // MARK: 좌표

    /// 쪽 안 좌표를 화면(PagesView) 좌표로. 한 쪽씩 보는 상태의 배치와 같다.
    func point(_ x: Double, _ y: Double, page: Int) -> CGPoint {
        let sizes = editor.pageSizes
        let widest = sizes.map(\.width).max()!
        let top = 28 + sizes.prefix(page).reduce(0) { $0 + $1.height + 20 }
        return CGPoint(x: 28 + (widest - sizes[page].width) / 2 + x, y: top + y)
    }

    func rect(_ row: Int, _ col: Int) -> CellRect {
        editor.table!.rects.first { rect in
            (rect.row..<rect.row + rect.rowSpan).contains(row) && (rect.col..<rect.col + rect.colSpan).contains(col)
        }!
    }

    func center(_ row: Int, _ col: Int) -> CGPoint {
        let cell = rect(row, col)
        return point(cell.cgRect.midX, cell.cgRect.midY, page: cell.pageIndex)
    }

    /// 그 자리로 마우스를 옮겼을 때의 마우스 모양.
    func cursor(at point: CGPoint) -> NSCursor {
        pages.mouseMoved(with: event(.mouseMoved, pages.convert(point, to: nil), []))
        return NSCursor.current
    }

    /// 표 도구 막대의 자리 (PagesView 좌표). 안 보이면 nil.
    func toolbarFrame() -> CGRect? {
        container.subviews.first { $0 is NSHostingView<TableToolbar> && !$0.isHidden }
            .map { pages.convert($0.frame, from: container) }
    }

    // MARK: 입력

    private func event(_ type: NSEvent.EventType, _ location: CGPoint, _ modifiers: NSEvent.ModifierFlags,
                       count: Int = 1) -> NSEvent
    {
        NSEvent.mouseEvent(with: type, location: location, modifierFlags: modifiers,
                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                           context: nil, eventNumber: 0, clickCount: count, pressure: 1)!
    }

    /// 입력 하나를 보내고 반영을 기다린다. 그동안의 편집은 실행 취소 한 번에 묶인다.
    /// 편집기가 스스로 되돌리는 기능을 볼 때는 `undo.groupsByEvent` 를 켜서 앱처럼 이벤트마다 묶이게 한다 (열린 묶음 안에서는 되돌릴 수 없다).
    private func step(_ work: () async -> Void) async {
        guard !undo.groupsByEvent else {
            await work()
            // 묶음은 앱이 이벤트 하나를 처리하고 나면 닫힌다. 편집은 그 뒤에 반영되어 다음 이벤트까지 열린 묶음에 든다.
            NSApp.postEvent(NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                               context: nil, subtype: 0, data1: 0, data2: 0)!, atStart: false)
            return await settle()
        }
        undo.beginUndoGrouping()
        await work()
        await settle()
        undo.endUndoGrouping()
    }

    /// PagesView 좌표로 누르고 끌고 뗀다. 창을 거쳐 보내서 위에 겹친 것이 있으면 그쪽이 받는다.
    func drag(_ points: [CGPoint], modifiers: NSEvent.ModifierFlags = []) async {
        await step { await sendDrag(points, modifiers: modifiers) }
    }

    private func sendDrag(_ points: [CGPoint], modifiers: NSEvent.ModifierFlags) async {
        let locations = points.map { pages.convert($0, to: nil) }
        window.sendEvent(event(.leftMouseDown, locations[0], modifiers))
        await settle()
        for location in locations.dropFirst() {
            window.sendEvent(event(.leftMouseDragged, location, modifiers))
            try? await Task.sleep(for: .milliseconds(30))
        }
        await settle()
        window.sendEvent(event(.leftMouseUp, locations.last!, modifiers))
    }

    func click(_ point: CGPoint, modifiers: NSEvent.ModifierFlags = []) async {
        await drag([point], modifiers: modifiers)
    }

    /// 연달아 `count` 번 누른다. `end` 를 주면 마지막에 누른 채로 거기까지 끈다.
    func click(_ point: CGPoint, count: Int, draggingTo end: CGPoint? = nil) async {
        let location = pages.convert(point, to: nil)
        await step {
            for number in 1...count {
                window.sendEvent(event(.leftMouseDown, location, [], count: number))
                if number == count, let end {
                    await settle()
                    window.sendEvent(event(.leftMouseDragged, pages.convert(end, to: nil), [], count: number))
                }
                window.sendEvent(event(.leftMouseUp, pages.convert(end ?? point, to: nil), [], count: number))
            }
        }
    }

    /// 입력기를 거치지 않는 키 (Home, End, Page Up·Down).
    func press(_ key: NSEvent.SpecialKey, _ modifiers: NSEvent.ModifierFlags = []) async {
        let characters = String(Character(key.unicodeScalar))
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers.union(.function), timestamp: 0,
                                     windowNumber: window.windowNumber, context: nil, characters: characters,
                                     charactersIgnoringModifiers: characters, isARepeat: false, keyCode: 0)!
        await step { pages.keyDown(with: event) }
    }

    /// 지금 고른 글 (시험용 클립보드로 복사해서 읽는다).
    func selectedText() async -> String {
        editor.pasteboard.clearContents()
        await run { editor.copy() }
        return editor.pasteboard.string(forType: .string) ?? ""
    }

    /// 커서가 든 문단의 글.
    func selectedLine() async -> String {
        pages.inputText.text
    }

    func wholeText() async -> String {
        await run { editor.perform(.selectAll) }
        return await selectedText()
    }

    func type(_ text: String) async {
        await step { pages.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0)) }
    }

    /// 입력기가 조합 중인 글자를 보내는 것처럼.
    func mark(_ text: String) async {
        await step {
            pages.setMarkedText(text, selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        }
    }

    func key(_ selector: Selector) async {
        await step { pages.doCommand(by: selector) }
    }

    func run(_ action: () -> Void) async {
        await step { action() }
    }

    /// 한 단계를 되돌리거나 다시 실행한다 (편집이 없던 단계는 건너뛴다).
    func undoOnce() async {
        undo.undo()
        await settle()
    }

    /// 실제로 문서를 바꾼 마지막 단계까지 되돌린다.
    func undoEdit() async {
        let revision = editor.revision
        while undo.canUndo, editor.revision == revision { await undoOnce() }
    }

    func redoOnce() async {
        undo.redo()
        await settle()
    }

    // MARK: 모양 판

    /// 창 안에 있는 AppKit 조작 요소를 위에서부터.
    func controls<Control: NSView>(_ type: Control.Type) -> [Control] {
        var found: [Control] = []
        func visit(_ view: NSView) {
            if let control = view as? Control, !control.isHiddenOrHasHiddenAncestor { found.append(control) }
            view.subviews.forEach(visit)
        }
        visit(window.contentView!)
        return found.sorted { $0.convert($0.bounds, to: nil).maxY > $1.convert($1.bounds, to: nil).maxY }
    }

    /// 조작 요소를 창 좌표에서 누른다. `end` 까지 끌면 막대가 따라온다.
    func press(_ view: NSView, at start: CGPoint, draggingTo end: CGPoint? = nil) async {
        let from = view.convert(start, to: nil), to = view.convert(end ?? start, to: nil)
        await step {
            // 누르고 있는 동안 AppKit 이 다음 이벤트를 직접 꺼내 가므로 미리 넣어 둔다.
            if end != nil {
                for part in [0.25, 0.5, 0.75, 1] {
                    let point = CGPoint(x: from.x + (to.x - from.x) * part, y: from.y + (to.y - from.y) * part)
                    NSApp.postEvent(event(.leftMouseDragged, point, []), atStart: false)
                }
            }
            NSApp.postEvent(event(.leftMouseUp, to, []), atStart: false)
            window.sendEvent(event(.leftMouseDown, from, []))
        }
    }

    /// 글자 칸에 값을 치고 Return 을 누른다.
    func fill(_ field: NSTextField, _ text: String, submits: Bool = true) async {
        await step {
            window.makeFirstResponder(field)
            guard let input = field.currentEditor() as? NSTextView else { return }
            input.selectAll(nil)
            input.insertText(text, replacementRange: input.selectedRange())
            if submits { input.doCommand(by: #selector(NSResponder.insertNewline(_:))) }
        }
    }

    /// 글자 칸에 커서를 둔 채 화살표를 누른다.
    func arrow(_ key: NSEvent.SpecialKey, in field: NSTextField) async {
        let characters = String(Character(key.unicodeScalar))
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad], timestamp: 0,
                                     windowNumber: window.windowNumber, context: nil, characters: characters,
                                     charactersIgnoringModifiers: characters, isARepeat: false, keyCode: key == .upArrow ? 126 : 125)!
        await step {
            window.makeFirstResponder(field)
            window.sendEvent(event)
        }
    }

    // MARK: 그림

    func picture(_ name: String, of view: NSView? = nil) async {
        if await photograph(view?.window ?? window, name) { return }
        guard let view = view ?? window.contentView else { return }
        // 처음 그릴 때 쪽 그림을 요청하고, 오면 다시 그린다.
        for _ in 0..<2 {
            view.layoutSubtreeIfNeeded()
            if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) { view.cacheDisplay(in: view.bounds, to: rep) }
            await settle()
        }
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? FileManager.default.createDirectory(at: pictures, withIntermediateDirectories: true)
        try? rep.representation(using: .png, properties: [:])?.write(to: pictures.appendingPathComponent("\(name).png"))
    }

    /// 화면에 합성된 모습 그대로 찍는다 (유리 단추와 막대는 이래야 보인다). 자기 창만 찍으므로 화면 기록 권한이 필요 없다.
    /// 화면에 걸친 창만 찍혀서, 찍는 동안만 맨 뒤에서 왼쪽 아래 구석에 4pt 걸친다. 화면이 꺼져 있거나 잠겨 있으면 못 찍는다.
    private func photograph(_ window: NSWindow, _ name: String) async -> Bool {
        guard Self.canPhotograph, let screen = NSScreen.screens.first?.frame else { return false }
        let home = window.frame.origin
        window.setFrameOrigin(CGPoint(x: screen.minX - window.frame.width + 4, y: screen.minY - window.frame.height + 4))
        defer { window.setFrameOrigin(home) }
        await settle()
        guard let image = await Self.image(of: window) else {
            Self.canPhotograph = false
            return false
        }
        try? FileManager.default.createDirectory(at: pictures, withIntermediateDirectories: true)
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
            .write(to: pictures.appendingPathComponent("\(name).png"))
        return true
    }

    private static var canPhotograph = true

    /// 창 그림. 화면이 꺼져 있으면 답이 오지 않으므로 잠깐만 기다린다 (엔진을 빌드하는 중이면 3초로는 모자란다).
    private static func image(of window: NSWindow) async -> CGImage? {
        let number = CGWindowID(window.windowNumber), size = window.frame.size
        return await withCheckedContinuation { continuation in
            var isDone = false
            func finish(_ image: CGImage?) {
                guard !isDone else { return }
                isDone = true
                continuation.resume(returning: image)
            }
            Task {
                guard let target = try? await SCShareableContent.currentProcess.windows.first(where: { $0.windowID == number })
                else { return finish(nil) }
                let setting = SCStreamConfiguration()
                setting.width = Int(size.width * 2)
                setting.height = Int(size.height * 2)
                setting.showsCursor = false
                finish(try? await SCScreenshotManager.captureImage(
                    contentFilter: SCContentFilter(desktopIndependentWindow: target), configuration: setting
                ))
            }
            Task {
                try? await Task.sleep(for: .seconds(8))
                finish(nil)
            }
        }
    }

    func close() {
        window.close()
        editor.close()
    }
}

func titles(_ menu: NSMenu) -> [String] {
    menu.items.map { $0.isSeparatorItem ? "—" : $0.title + ($0.isEnabled ? "" : "(꺼짐)") + ($0.state == .on ? "✓" : "") }
}

func tableEditing() async {
    print("— 새 문서")
    let stage = await Stage()
    let editor = stage.editor
    await stage.click(stage.point(200, 160, page: 0))
    await stage.type("표 만들기 시험")
    let textLine = stage.point(editor.caret!.x - 4, editor.caret!.y + editor.caret!.height / 2, page: 0)
    check("표 밖에서는 도구 막대가 없음", editor.table == nil)
    await stage.run { editor.insertTable(rows: 4, cols: 4) }
    check("표 넣기, 커서는 첫 셀", editor.table?.info.rowCount == 4 && editor.table?.info.cell == 0)
    for (index, name) in ["이름", "국어", "수학", "합계"].enumerated() {
        if index > 0 { await stage.key(#selector(NSResponder.insertTab(_:))) }
        await stage.type(name)
    }
    for (row, line) in [["홍길동", "90", "85"], ["김철수", "75", "95"]].enumerated() {
        for (col, text) in line.enumerated() {
            await stage.click(stage.center(row + 1, col))
            await stage.type(text)
        }
    }
    await stage.click(stage.center(1, 3))
    await stage.run { editor.table(.formula(TableFormula(function: .sum, direction: .left))) }
    await stage.picture("01-표와 도구 막대")
    check("눌러서 옮긴 셀", editor.table?.info.caretCell.row == 1 && editor.table?.info.caretCell.col == 3)
    check("가로 합계", editor.table?.info.hasFormula == true)

    print("— 한글 조합 중에 다른 곳 누르기")
    await stage.click(stage.center(3, 0))
    for piece in ["ㅊ", "초", "총"] { await stage.mark(piece) }
    check("조합 중", stage.pages.hasMarkedText() && editor.isComposing)
    await stage.click(stage.center(3, 1))
    check("누르면 확정되고 입력기 조합도 끝남", !stage.pages.hasMarkedText() && !editor.isComposing)
    await stage.type("표")
    await stage.drag([stage.center(3, 0), stage.center(3, 1)])
    await stage.run { editor.copy() }
    check("글자가 두 번 들어가지 않음", editor.pasteboard.string(forType: .string) == "총\t표",
          editor.pasteboard.string(forType: .string) ?? "없음")
    await stage.run { editor.table(.clearCells) }

    print("— 셀 블록")
    await stage.drag([stage.center(0, 0), stage.center(0, 2), stage.center(0, 3)])
    check("끌어서 첫 줄 고르기", editor.table?.block == CellBlock(startRow: 0, startCol: 0, endRow: 0, endCol: 3),
          "\(String(describing: editor.table?.block))")
    await stage.run { editor.table(.fill("#DCE6F2")) }
    await stage.run { editor.toggle(\.bold) }
    await stage.run { editor.format(ParaFormat(alignment: .center)) }
    await stage.picture("02-셀 블록")
    check("블록에 진하게", editor.formatState?.char.bold == true && editor.table?.block != nil)
    await stage.key(#selector(NSResponder.moveDownAndModifySelection(_:)))
    check("⇧↓ 로 블록 늘리기", editor.table?.block?.rowCount == 2)
    await stage.key(#selector(NSResponder.cancelOperation(_:)))
    check("Esc 로 풀기", editor.table?.block == nil && editor.table != nil)
    await stage.run { editor.extendCellBlock() }
    await stage.run { editor.extendCellBlock() }
    check("F5 두 번 → 표 전체", editor.table?.block == editor.table?.info.whole)
    await stage.click(stage.center(2, 1))
    check("다른 셀을 누르면 풀림", editor.table?.block == nil && editor.table?.info.caretCell.row == 2)
    await stage.click(stage.center(3, 3), modifiers: .shift)
    check("⇧클릭으로 블록", editor.table?.block == CellBlock(startRow: 2, startCol: 1, endRow: 3, endCol: 3),
          "\(String(describing: editor.table?.block))")

    print("— 오른쪽 클릭 메뉴")
    let inside = stage.center(2, 2)
    func contextMenu(at point: CGPoint) -> NSMenu? {
        let event = NSEvent.mouseEvent(with: .rightMouseDown, location: stage.pages.convert(point, to: nil), modifierFlags: [],
                                       timestamp: 0, windowNumber: stage.window.windowNumber, context: nil, eventNumber: 0,
                                       clickCount: 1, pressure: 1)!
        return stage.pages.menu(for: event)
    }
    var menu = titles(contextMenu(at: inside)!)
    check("블록 안에서 열면 블록이 남고 합치기가 켜짐", editor.table?.block != nil && menu.contains("셀 합치기")
          && menu.contains("위에 2줄 추가") && menu.contains("오른쪽에 3칸 추가"), "\(menu)")
    print("  ", menu.joined(separator: " | "))
    menu = titles(contextMenu(at: stage.center(0, 0))!)
    check("블록 밖에서 열면 그 셀로 옮김", editor.table?.block == nil && editor.table?.info.cell == 0 && menu.contains("위에 줄 추가")
          && menu.contains("셀 합치기(꺼짐)"), "\(menu)")
    menu = titles(contextMenu(at: textLine)!)
    check("표 밖에서는 표 넣기만", menu.contains("표 넣기…") && !menu.contains("셀 합치기"), "\(menu)")

    print("— 경계선 끌기")
    await stage.click(inside)
    await stage.click(stage.center(1, 1))
    let before = editor.table!.info.columnWidths
    let border = stage.rect(1, 0)
    let edge = stage.point(border.x + border.w, border.cgRect.midY, page: 0)
    check("마우스 모양: 세로 경계·가로 경계·글·바깥", stage.cursor(at: edge) == .columnResize
          && stage.cursor(at: stage.point(border.cgRect.midX, border.y + border.h, page: 0)) == .rowResize
          && stage.cursor(at: stage.center(1, 1)) == .iBeam && stage.cursor(at: CGPoint(x: 5, y: 300)) == .arrow)
    let toolbar = stage.toolbarFrame()
    check("도구 막대는 표 오른쪽 여백에 있고, 그 위에서는 화살표", toolbar.map { stage.cursor(at: CGPoint(x: $0.midX, y: $0.midY)) } == .arrow
          && toolbar!.minX > stage.point(stage.rect(0, 3).x + stage.rect(0, 3).w, 0, page: 0).x, "\(String(describing: toolbar))")
    await stage.drag([edge, CGPoint(x: edge.x - 20, y: edge.y), CGPoint(x: edge.x - 40, y: edge.y)])
    let after = editor.table!.info.columnWidths
    check("칸 경계 40px 왼쪽으로", abs(before[0] - after[0] - 3000) < 20 && abs(after[1] - before[1] - 3000) < 20
          && after[2] == before[2], "\(before) → \(after)")
    let old = stage.rect(1, 1)
    let bottom = stage.point(old.cgRect.midX, old.y + old.h, page: 0)
    await stage.drag([bottom, CGPoint(x: bottom.x, y: bottom.y + 25)])
    check("줄 경계 25px 아래로", abs(stage.rect(1, 1).h - old.h - 25) < 1.5, "\(old.h) → \(stage.rect(1, 1).h)")
    await stage.click(edge)
    check("경계를 누르기만 하면 크기는 그대로", editor.table!.info.columnWidths == after)

    print("— 합치기·나누기·지우기")
    await stage.drag([stage.center(3, 0), stage.center(3, 2)])
    await stage.run { editor.table(.mergeCells) }
    check("셀 합치기", editor.table?.info.caretCell.colSpan == 3)
    await stage.type("합친 셀")
    await stage.run { editor.table(.borders(TableBorderPreset.outside.edges, TableBorderLine(kind: .double, width: 7, color: "#C00000"))) }
    await stage.picture("03-합치기와 테두리")
    await stage.click(stage.center(3, 3))
    await stage.key(#selector(NSResponder.insertTab(_:)))
    check("마지막 셀에서 Tab → 줄 추가와 안내", editor.table?.info.rowCount == 5 && editor.notice != nil, editor.notice?.text ?? "안내 없음")

    print("— 실행 취소")
    let undo = stage.undo
    await stage.undoOnce()
    check("줄 추가 되돌리기", editor.table?.info.rowCount == 4, "\(String(describing: editor.table?.info.rowCount))")
    var count = 0
    while undo.canUndo, count < 80 {
        await stage.undoOnce()
        count += 1
    }
    check("모두 되돌리면 빈 문서 (\(count)번)", editor.table == nil && editor.pageSizes.count == 1)
    await stage.picture("04-모두 되돌림")
    for _ in 0..<count + 1 { await stage.redoOnce() }
    await stage.click(CGPoint(x: textLine.x - 60, y: textLine.y + 26))
    check("모두 다시 실행", editor.table?.info.rowCount == 5, "\(String(describing: editor.table?.info.rowCount))")

    print("— 창")
    await stage.run { editor.isRulerVisible = true }
    await stage.picture("05-눈금자와 함께")
    stage.window.setContentSize(CGSize(width: 640, height: 560))
    await stage.settle()
    await stage.picture("06-좁은 창")
    // 막대가 넘치면 가운데를 맞춘 채 양쪽이 잘린다.
    let sizeField = stage.controls(NSTextField.self).first { $0.isEditable }
    let left = sizeField.map { $0.convert($0.bounds, to: nil).minX } ?? 0
    check("좁은 창에서도 서식 도구 모음이 잘리지 않음", left > 145, "크기 칸의 왼쪽 \(left)")
    stage.close()
}

/// 키보드로 옮기고 지우기, 두 번·세 번 누르기, 입력기가 이미 넣은 글자를 바꾸기.
func keys() async {
    func offset(_ stage: Stage) -> Int { Int(stage.editor.selection!.focus.scalarOffset) }
    func paragraph(_ stage: Stage) -> Int { Int(stage.editor.selection!.focus.leafParagraph) }

    print("— 줄과 낱말")
    let stage = await Stage()
    let editor = stage.editor
    await stage.click(stage.point(200, 160, page: 0))
    let sentence = "가나다 라마바 사아자, 차카타 파하. "
    await stage.type(String(repeating: sentence, count: 6))
    let top = editor.caret!
    await stage.key(#selector(NSResponder.moveToBeginningOfDocument(_:)))
    let first = editor.caret!
    check("⌘↑ 문서 처음으로", offset(stage) == 0 && first.y < top.y)
    await stage.press(.end)
    let end = editor.caret!
    let wrap = offset(stage)
    check("End: 같은 줄의 끝", end.y == first.y && end.x > 600 && wrap > 20 && wrap < sentence.count * 6, "\(end) 칸\(wrap)")
    await stage.type("◇")
    check("  그 자리에 글자가 들어감", offset(stage) == wrap + 1)
    await stage.undoEdit()
    await stage.key(#selector(NSResponder.moveToBeginningOfDocument(_:)))
    await stage.press(.end)
    await stage.key(#selector(NSResponder.moveDown(_:)))
    check("  ↓ 는 바로 아랫줄로", editor.caret!.y > first.y && editor.caret!.y - first.y < 40, "\(first.y) → \(editor.caret!.y)")
    await stage.press(.home)
    check("Home: 둘째 줄의 처음", offset(stage) == wrap && editor.caret!.x == first.x, "칸\(offset(stage)) \(editor.caret!.x)")
    await stage.press(.end, .shift)
    let selected = await stage.selectedText()
    check("⇧End: 줄 끝까지 고르기", selected.count > 20 && selected.count < wrap * 2, selected)
    await stage.key(#selector(NSResponder.moveToEndOfDocument(_:)))
    check("⌘↓ 문서 끝으로", offset(stage) == sentence.count * 6)
    await stage.key(#selector(NSResponder.moveWordLeft(_:)))
    check("⌥← 낱말 앞으로", offset(stage) == sentence.count * 6 - 4, "\(offset(stage))")
    await stage.key(#selector(NSResponder.moveWordRight(_:)))
    check("⌥→ 낱말 끝으로", offset(stage) == sentence.count * 6 - 2, "\(offset(stage))")
    await stage.key(#selector(NSResponder.deleteWordBackward(_:)))
    check("⌥⌫ 낱말 지우기", offset(stage) == sentence.count * 6 - 4, "\(offset(stage))")
    await stage.key(#selector(NSResponder.deleteToBeginningOfLine(_:)))
    check("⌘⌫ 줄 처음까지 지우기", editor.caret!.y > first.y && offset(stage) <= sentence.count * 6 - 20, "\(offset(stage))")
    await stage.undoEdit()
    await stage.undoEdit()

    print("— 줄바꿈과 탭")
    await stage.key(#selector(NSResponder.moveToEndOfDocument(_:)))
    let before = editor.caret!
    await stage.key(#selector(NSResponder.insertLineBreak(_:)))
    check("강제 줄바꿈: 같은 문단에서 다음 줄", paragraph(stage) == 0 && editor.caret!.y > before.y, "\(String(describing: editor.selection))")
    await stage.type("다음 줄")
    await stage.key(#selector(NSResponder.insertNewline(_:)))
    check("Return: 새 문단", paragraph(stage) == 1 && offset(stage) == 0)
    let left = editor.caret!.x
    await stage.key(#selector(NSResponder.insertTab(_:)))
    check("Tab: 탭 문자", offset(stage) == 1 && editor.caret!.x > left + 20, "\(left) → \(editor.caret!.x) \(editor.notice ?? "")")
    await stage.type("탭 뒤 english word")

    print("— 두 번·세 번 누르기")
    let y = editor.caret!.y + editor.caret!.height / 2
    let word = stage.point(editor.caret!.x - 8, y, page: 0)
    let start = stage.point(left + 45, y, page: 0)
    await stage.click(word, count: 2)
    var text = await stage.selectedText()
    check("두 번 누르면 낱말", text == "word", text)
    await stage.click(word, count: 2, draggingTo: start)
    text = await stage.selectedText()
    check("  이어서 끌면 낱말 단위로 늘어남", text.hasSuffix("english word") && text.hasPrefix("탭"), text)
    await stage.click(word, count: 3)
    text = await stage.selectedText()
    check("세 번 누르면 문단", text == "\t탭 뒤 english word", text)

    print("— 입력기가 넣은 글자 바꾸기")
    await stage.key(#selector(NSResponder.moveToEndOfDocument(_:)))
    await stage.type(" cafe")
    let caret = stage.pages.selectedRange()
    check("입력기에 커서 둘레의 글을 알려 줌", stage.pages.attributedSubstring(
        forProposedRange: NSRange(location: caret.location - 4, length: 4), actualRange: nil)?.string == "cafe", "\(caret)")
    await stage.run { stage.pages.insertText("é", replacementRange: NSRange(location: caret.location - 1, length: 1)) }
    text = await stage.wholeText()
    check("길게 눌러 악센트 고르기", text.hasSuffix(" café"), String(text.suffix(10)))
    stage.close()

    print("— 표가 든 줄")
    let table = await Stage()
    await table.click(table.point(200, 160, page: 0))
    await table.type("앞")
    await table.run { table.editor.insertTable(rows: 2, cols: 2) }
    await table.key(#selector(NSResponder.insertTabIgnoringFieldEditor(_:)))
    check("셀 안에서 ⌥Tab: 탭 문자", offset(table) == 1 && table.editor.table?.info.cell == 0)
    await table.type("셀")
    let copied = await table.wholeText()
    check("셀 안에서 모두 선택", copied == "\t셀", copied.debugDescription)
    await table.key(#selector(NSResponder.moveToBeginningOfDocument(_:)))
    await table.key(#selector(NSResponder.moveDown(_:)))
    await table.key(#selector(NSResponder.moveToEndOfDocument(_:)))
    let tables = { table.editor.layoutCodeCounts.first { $0.kind == "table" }?.count ?? 0 }
    await table.run { table.editor.perform(.selectAll) }
    await table.run { table.editor.copy() }
    await table.key(#selector(NSResponder.moveToEndOfDocument(_:)))
    await table.run { table.editor.paste() }
    await table.run { table.editor.showLayoutCodes() }
    check("표가 든 내용을 복사해서 붙이면 표도 함께", tables() == 2, "\(tables())개")
    table.editor.isLayoutCodesPresented = false
    table.close()
    // 글자처럼 흐르는 개체(수식·그림)가 든 문서를 주면 두 번에 나눠 지우는지 본다.
    if let path = ProcessInfo.processInfo.environment["UIPROBE_OBJECTS"], let data = try? Data(contentsOf: URL(fileURLWithPath: path)) {
        await deletingObject(data)
    }

    print("— 표로 끝나는 문서")
    let ending = await Stage()
    await ending.click(ending.point(200, 160, page: 0))
    await ending.run { ending.editor.insertTable(rows: 2, cols: 2) }
    for _ in 0..<2 { await ending.key(#selector(NSResponder.moveDown(_:))) }
    check("마지막 줄에서 ↓ 는 표 밖으로", ending.editor.selection?.focus.isInTable == false, "\(String(describing: ending.editor.selection?.focus))")
    await ending.type("표 뒤")
    check("  이어서 쓸 수 있음", await ending.selectedLine().contains("표 뒤"))
    ending.close()

    print("— 화면 단위로 옮기기")
    let long = await Stage()
    await long.click(long.point(200, 160, page: 0))
    long.editor.pasteboard.clearContents()
    long.editor.pasteboard.setString((1...150).map { "\($0)번째 줄" }.joined(separator: "\n"), forType: .string)
    await long.run { long.editor.paste() }
    await long.key(#selector(NSResponder.moveToBeginningOfDocument(_:)))
    await long.press(.pageDown)
    let one = paragraph(long)
    await long.press(.pageDown)
    let two = paragraph(long)
    check("Page Down 두 번", one > 10 && two > one + 10 && long.pages.visibleRect.minY > 100, "문단 \(one), \(two)")
    await long.press(.pageUp)
    check("Page Up", paragraph(long) < two, "문단 \(paragraph(long))")
    long.close()
}

func deletingObject(_ data: Data) async {
    print("— 개체 지우기")
    let stage = await Stage(data: data)
    let editor = stage.editor
    await stage.key(#selector(NSResponder.moveToBeginningOfDocument(_:)))
    // 개체 바로 뒤로 간다.
    for _ in 0..<400 {
        let text = stage.pages.inputText
        if text.selection.location > 0, (text.text as NSString).character(at: text.selection.location - 1) == 0xFFFC { break }
        await stage.key(#selector(NSResponder.moveRight(_:)))
    }
    await stage.run { editor.showLayoutCodes() }
    let before = editor.layoutCodeCounts.reduce(0) { $0 + $1.count }
    await stage.key(#selector(NSResponder.deleteBackward(_:)))
    check("⌫: 먼저 개체를 고르고 알려 줌", editor.selection?.isCollapsed == false && editor.notice != nil
          && !editor.selectionRects.isEmpty, "\(editor.notice ?? "안내 없음") \(editor.selectionRects)")
    await stage.picture("13-고른 개체")
    await stage.run { editor.copy() }
    await stage.key(#selector(NSResponder.deleteBackward(_:)))
    await stage.run { editor.showLayoutCodes() }
    check("  한 번 더 누르면 지움", editor.layoutCodeCounts.reduce(0) { $0 + $1.count } == before - 1)
    await stage.run { editor.paste() }
    await stage.run { editor.showLayoutCodes() }
    check("  복사해 둔 개체를 붙이면 돌아옴", editor.layoutCodeCounts.reduce(0) { $0 + $1.count } == before)
    editor.isLayoutCodesPresented = false
    stage.close()
}

/// 셀 블록 복사와, 표 안팎에 붙이기. 사용자의 클립보드는 쓰지 않는다.
func clipboard() async {
    let stage = await Stage()
    let editor = stage.editor
    await stage.click(stage.point(200, 160, page: 0))
    await stage.type("표 만들기 시험")
    let textLine = stage.point(editor.caret!.x - 4, editor.caret!.y + editor.caret!.height / 2, page: 0)
    await stage.run { editor.insertTable(rows: 4, cols: 4) }
    for (row, line) in [["이름", "국어"], ["홍길동", "90"]].enumerated() {
        for (col, text) in line.enumerated() {
            await stage.click(stage.center(row, col))
            await stage.type(text)
        }
    }
    print("— 복사·붙이기")
    let general = NSPasteboard.general.changeCount
    await stage.drag([stage.center(0, 0), stage.center(1, 1)])
    await stage.run { editor.copy() }
    check("셀 블록 복사", editor.pasteboard.string(forType: .string) == "이름\t국어\n홍길동\t90",
          editor.pasteboard.string(forType: .string) ?? "없음")
    await stage.click(stage.center(2, 2))
    await stage.run { editor.paste() }
    await stage.drag([stage.center(2, 2), stage.center(3, 3)])
    await stage.run { editor.copy() }
    check("표 안에 붙이면 지금 셀부터 채움", editor.pasteboard.string(forType: .string) == "이름\t국어\n홍길동\t90",
          editor.pasteboard.string(forType: .string) ?? "없음")
    await stage.undoEdit()
    // "시험" 두 글자를 골라 두고 붙이면 그 글자를 대신한다.
    await stage.click(textLine)
    await stage.key(#selector(NSResponder.moveToEndOfLine(_:)))
    await stage.key(#selector(NSResponder.moveLeftAndModifySelection(_:)))
    await stage.key(#selector(NSResponder.moveLeftAndModifySelection(_:)))
    await stage.run { editor.paste() }
    check("본문에 붙이면 새 표", editor.table?.info.rowCount == 2 && editor.table?.info.colCount == 2 && editor.table?.info.cell == 0,
          "\(String(describing: editor.table?.info.rowCount))")
    await stage.picture("12-붙인 표")
    editor.isFindBarVisible = true
    editor.findText = "시험"
    try? await Task.sleep(for: .milliseconds(600))
    check("골라 둔 글자를 대신함", editor.findTotal == 0, "시험 \(editor.findTotal)개")
    editor.closeFind()
    await stage.undoEdit()
    check("사용자의 클립보드는 그대로", NSPasteboard.general.changeCount == general)
    stage.close()
}

/// 자동 저장이 하는 것처럼 백그라운드 스레드에서 저장본을 만든다.
nonisolated func snapshotInBackground<Document: ReferenceFileDocument>(_ document: Document) -> Document.Snapshot? {
    nonisolated(unsafe) var result: Document.Snapshot?
    let done = DispatchSemaphore(value: 0)
    DispatchQueue.global().async {
        result = try? document.snapshot(contentType: .hwpx)
        done.signal()
    }
    done.wait()
    return result
}

/// 입력이 밀려 있을 때 자동 저장이 끼어들어도 꺼지거나 빠지는 글자가 없는지.
func saving() async {
    print("— 자동 저장")
    let stage = await Stage()
    let editor = stage.editor
    await stage.click(stage.point(200, 160, page: 0))
    await stage.run { editor.insertTable(rows: 3, cols: 3) }
    var data: Data?
    await stage.run {
        // 반영을 기다리지 않고 이어서 보낸 뒤 바로 저장한다 (메인 스레드는 저장이 끝날 때까지 막혀 있다).
        for text in ["저", "장", " ", "시", "험"] { stage.pages.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0)) }
        editor.table(.insertRows(below: true, count: 1, enter: false))
        data = snapshotInBackground(stage.document)
    }
    check("백그라운드에서 저장본을 만듦", data?.isEmpty == false)
    check("저장한 뒤 화면 상태도 맞음", editor.table?.info.rowCount == 4 && stage.undo.canUndo, "\(String(describing: editor.table?.info.rowCount))")
    let reopened = await Stage(data: data ?? Data())
    reopened.editor.isFindBarVisible = true
    reopened.editor.findText = "저장 시험"
    for _ in 0..<50 where reopened.editor.findTotal == 0 { try? await Task.sleep(for: .milliseconds(100)) }
    check("저장본에 밀려 있던 입력이 모두 들어 있음", reopened.editor.findTotal == 1, "\(reopened.editor.findTotal)")
    reopened.close()
    stage.close()

    print("— 조합 중에 자동 저장")
    // (저장 전 조합, 저장 뒤 입력기가 보내는 것, 남아야 할 글)
    let cases: [(String, [String], (Stage) async -> Void, String)] = [
        ("이어서 받침을 붙임", ["ㅎ", "하"], { await $0.mark("한"); await $0.type("한") }, "가한"),
        ("그대로 확정", ["ㅎ", "하"], { await $0.type("하") }, "가하"),
        ("다른 곳을 누름", ["ㅎ", "하"], { await $0.click($0.point(400, 300, page: 0)) }, "가하"),
        ("조합하던 글자를 지움", ["ㅎ"], { await $0.mark(""); await $0.type("나") }, "가나"),
        ("다음 글자로 넘어감", ["ㅎ", "하"], { await $0.type("하"); await $0.mark("ㄴ"); await $0.mark("나"); await $0.type("나") }, "가하나"),
    ]
    for (label, before, after, expected) in cases {
        let stage = await Stage()
        await stage.click(stage.point(200, 160, page: 0))
        await stage.type("가")
        for piece in before { await stage.mark(piece) }
        let saved = snapshotInBackground(stage.document)
        await stage.settle()
        await after(stage)
        await stage.run { stage.editor.perform(.selectAll) }
        await stage.run { stage.editor.copy() }
        let text = stage.editor.pasteboard.string(forType: .string) ?? "없음"
        check("\(label) → \(expected)", text == expected && saved != nil, text)
        var count = 0
        while stage.undo.canUndo, count < 20 { await stage.undoOnce(); count += 1 }
        await stage.run { stage.editor.perform(.selectAll) }
        check("  모두 되돌리면 빈 문서", stage.editor.selection?.isCollapsed == true, "\(String(describing: stage.editor.selection))")
        stage.close()
    }
}

/// 표 넣기 격자를 실제 마우스로 누르기.
func picker() async {
    print("— 표 넣기 격자 누르기")
    var picked: (Int, Int)?
    let host = NSHostingView(rootView: TableSizePicker(
        gridRows: 8, gridCols: 10, limit: 1...100, initial: (3, 3), buttonTitle: "넣기"
    ) { picked = ($0, $1) }.padding(16))
    let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -6000, y: -4000), size: host.fittingSize),
                          styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderBack(nil)
    try? await Task.sleep(for: .milliseconds(200))
    // 제목 아래 격자: 셀 20pt, 사이 3pt. 넷째 줄 다섯째 칸의 가운데.
    let gridTop = host.fittingSize.height - 16 - 22 - 10 - 1 - 10 - (8 * 23 - 3)
    let point = CGPoint(x: 16 + 4 * 23 + 10, y: host.fittingSize.height - (gridTop + 3 * 23 + 10))
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        window.sendEvent(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        try? await Task.sleep(for: .milliseconds(100))
    }
    check("넷째 줄 다섯째 칸을 누르면 4줄 5칸", picked.map { $0 == (4, 5) } ?? false, "\(String(describing: picked))")
    window.close()
}

/// 배경·테두리·크기 고르기 창의 모양.
func panels() async {
    print("— 고르기 창")
    let stage = await Stage()
    await stage.click(stage.point(200, 160, page: 0))
    await stage.run { stage.editor.insertTable(rows: 3, cols: 3) }
    for (name, view) in [
        ("07-표 넣기", AnyView(TableSizePicker(gridRows: 8, gridCols: 10, limit: 1...100, initial: (3, 4), buttonTitle: "넣기") { _, _ in }.padding(16))),
        ("08-셀 나누기", AnyView(SplitCellsSheet(editor: stage.editor))),
        ("09-배경", AnyView(TableFillPicker(editor: stage.editor))),
        ("10-테두리", AnyView(TableBorderPicker(editor: stage.editor))),
        ("11-도구 막대", AnyView(TableToolbar(editor: stage.editor).padding(10))),
        ("12-글머리표", AnyView(BulletGallery(current: "□") { _ in }.padding(12).frame(width: 252))),
        ("13-번호", AnyView(NumberGallery(current: .standard) { _ in }.padding(12).frame(width: 348))),
    ] {
        let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -6000, y: -4000), size: host.fittingSize),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        window.contentView = host
        window.orderBack(nil)
        await stage.settle()
        await stage.picture(name, of: host)
        window.close()
    }
    stage.close()
}

/// 첫 실행 안내의 카드들. 글이 카드를 넘치지 않는지 그림으로 본다.
func cards() async {
    print("— 사용법 카드")
    let stage = await Stage()
    let host = NSHostingView(rootView: OnboardingView {}.background(Color(nsColor: .windowBackgroundColor)))
    let size = host.fittingSize
    let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -6000, y: -4000), size: size), styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = appearance
    window.contentView = host
    window.orderBack(nil)
    for page in 1...5 {
        await stage.settle()
        await stage.picture("40-사용법 \(page)", of: host)
        // 오른쪽 아래의 "다음".
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            window.sendEvent(NSEvent.mouseEvent(with: type, location: CGPoint(x: size.width - 45, y: 36), modifierFlags: [],
                                                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        }
        try? await Task.sleep(for: .milliseconds(400))
    }
    window.close()
    stage.close()
}

/// 모양 판: 실제 조작 요소로 바꾸고, 문서와 판이 함께 바뀌는지.
func shape() async {
    print("— 모양 판")
    let stage = await Stage(size: CGSize(width: 1180, height: 900))
    let editor = stage.editor
    await stage.click(stage.point(200, 160, page: 0))
    await stage.type("자간과 장평 Shape 123 바꾸기")
    await stage.run { editor.perform(.selectAll) }
    await stage.run { editor.showShapePanel(.char) }
    try? await Task.sleep(for: .milliseconds(400))
    let undo = stage.undo
    func char() -> CharFormat { editor.formatState?.char ?? CharFormat() }
    func para() -> ParaFormat { editor.formatState?.para ?? ParaFormat() }
    /// 화살표의 위쪽이나 아래쪽 절반.
    func arrow(_ stepper: NSStepper, up: Bool) -> CGPoint {
        CGPoint(x: stepper.bounds.midX, y: stepper.bounds.height * ((up != stepper.isFlipped) ? 0.75 : 0.25))
    }
    /// 숫자 칸들: 도구 모음의 크기 칸은 빼고 판에 있는 것만.
    func fields() -> [NSTextField] {
        stage.controls(NSTextField.self).filter { $0.isEditable && $0.convert($0.bounds, to: nil).minX > 850 }
    }

    print("— 글자 모양")
    await stage.press(stage.controls(NSStepper.self)[0], at: arrow(stage.controls(NSStepper.self)[0], up: true))
    check("크기 화살표 위로: 11pt", char().fontSize == 11, "\(String(describing: char().fontSize))")
    await stage.fill(fields()[0], "20")
    check("크기 칸에 20 넣고 Return", char().fontSize == 20, "\(String(describing: char().fontSize))")
    check("  문서로 돌아와 바로 쓸 수 있음", stage.window.firstResponder === stage.pages, "\(String(describing: stage.window.firstResponder))")
    check("  선택은 그대로", editor.selection?.isCollapsed == false)
    await stage.arrow(.upArrow, in: fields()[0])
    check("크기 칸에서 ↑: 21pt", char().fontSize == 21 && fields()[0].stringValue == "21", "\(String(describing: char().fontSize))")
    await stage.arrow(.downArrow, in: fields()[0])
    await stage.fill(fields()[0], "가나")
    check("숫자가 아니면 원래 값으로", char().fontSize == 20 && fields()[0].stringValue == "20", fields()[0].stringValue)
    let spacing = stage.controls(NSStepper.self)[1]
    // 자간 막대: 화살표 줄 바로 아래. 가운데(0)에서 오른쪽으로 끈다.
    let row = spacing.convert(spacing.bounds, to: nil)
    let knob = CGPoint(x: (850 + row.maxX) / 2 + 45, y: row.midY - 19)
    let container = stage.window.contentView!
    let before = editor.revision
    await stage.press(container, at: container.convert(knob, from: nil), draggingTo: container.convert(CGPoint(x: knob.x + 60, y: knob.y), from: nil))
    check("자간 막대 끌기", (char().spacing ?? 0) > 5 && editor.revision > before, "\(String(describing: char().spacing))")
    await stage.picture("14-글자 모양")
    await stage.undoEdit()
    check("  끌면서 바뀐 것은 한 번에 되돌아감", char().spacing == 0, "\(String(describing: char().spacing))")
    await stage.fill(fields()[2], "80")
    check("장평 칸에 80", char().ratio == 80, "\(String(describing: char().ratio))")

    print("— 섞인 값")
    await stage.key(#selector(NSResponder.moveToEndOfDocument(_:)))
    for _ in 0..<3 { await stage.key(#selector(NSResponder.moveLeftAndModifySelection(_:))) }
    await stage.fill(fields()[0], "30")
    await stage.run { editor.perform(.selectAll) }
    check("크기가 섞이면 칸을 비움", char().fontSize == nil && fields()[0].stringValue.isEmpty, fields()[0].stringValue)
    await stage.press(stage.controls(NSStepper.self)[0], at: arrow(stage.controls(NSStepper.self)[0], up: true))
    await stage.key(#selector(NSResponder.moveToBeginningOfDocument(_:)))
    let small = char().fontSize
    await stage.key(#selector(NSResponder.moveToEndOfDocument(_:)))
    check("화살표는 저마다 1pt 씩", small == 21 && char().fontSize == 31, "\(String(describing: small)) \(String(describing: char().fontSize))")

    print("— 커서에서 정하고 이어 쓰기")
    await stage.fill(fields()[0], "12")
    await stage.type("작은 글")
    await stage.key(#selector(NSResponder.moveLeft(_:)))
    check("넣은 크기로 써짐", char().fontSize == 12, "\(String(describing: char().fontSize))")
    await stage.key(#selector(NSResponder.moveToBeginningOfDocument(_:)))
    check("앞 글자는 그대로", char().fontSize == 21)

    print("— Return 없이 칸을 떠나기")
    await stage.key(#selector(NSResponder.moveToEndOfDocument(_:)))
    await stage.key(#selector(NSResponder.insertNewline(_:)))
    await stage.type("둘째 줄")
    let second = editor.caret!
    await stage.click(stage.point(150, 160, page: 0), count: 3)
    await stage.fill(fields()[0], "18", submits: false)
    await stage.click(stage.point(second.x, second.y + second.height / 2, page: 0))
    check("누른 줄의 값이 보임", char().fontSize == 12 && fields()[0].stringValue == "12", "\(String(describing: char().fontSize)) \(fields()[0].stringValue)")
    await stage.key(#selector(NSResponder.moveToBeginningOfDocument(_:)))
    check("고르고 있던 줄에 적용", char().fontSize == 18, "\(String(describing: char().fontSize))")
    for _ in 0..<3 { await stage.undoEdit() }
    await stage.key(#selector(NSResponder.moveToBeginningOfDocument(_:)))
    check("  되돌림", char().fontSize == 21, "\(String(describing: char().fontSize))")

    print("— 단축키")
    let bar = NSMenu(), item = NSMenuItem()
    let menu = NSMenu(title: "서식")
    let probe = MenuProbe()
    let shape = NSMenuItem(title: "문단 모양…", action: #selector(MenuProbe.fire), keyEquivalent: "t")
    shape.keyEquivalentModifierMask = .option
    shape.target = probe
    probe.action = { editor.showShapePanel(.para) }
    menu.addItem(shape)
    item.submenu = menu
    bar.addItem(item)
    NSApp.mainMenu = bar
    let bigger = NSMenuItem(title: "글자 크게", action: #selector(MenuProbe.fire), keyEquivalent: "e")
    bigger.keyEquivalentModifierMask = [.option, .shift]
    let grow = MenuProbe()
    bigger.target = grow
    grow.action = { editor.format(CharFormat(fontSizeDelta: 1)) }
    menu.addItem(bigger)
    /// 입력 상태마다 AppKit 이 주는 글자가 다르다.
    func press(_ characters: String, _ ignoring: String, _ modifiers: NSEvent.ModifierFlags, _ keyCode: UInt16) async {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: stage.window.windowNumber,
                                     context: nil, characters: characters, charactersIgnoringModifiers: ignoring, isARepeat: false, keyCode: keyCode)!
        await stage.run { stage.pages.keyDown(with: event) }
    }
    await press("E", "ㄸ", [.option, .shift], 14)
    check("한글 입력 상태에서 ⌥⇧E: 글자 크게", char().fontSize == 22, "\(String(describing: char().fontSize))")
    await press("´", "E", [.option, .shift], 14)
    check("영문 입력 상태에서 ⌥⇧E", char().fontSize == 23, "\(String(describing: char().fontSize))")
    await press("t", "ㅅ", .option, 17)
    check("한글 입력 상태에서 ⌥T", editor.isShapePanelVisible && editor.shapeTab == .para)
    try? await Task.sleep(for: .milliseconds(400))

    print("— 문단 모양")
    await stage.fill(fields()[0], "30")
    check("왼쪽 여백 30pt", para().marginLeft == 30, "\(String(describing: para().marginLeft))")
    await stage.press(stage.controls(NSStepper.self)[2], at: arrow(stage.controls(NSStepper.self)[2], up: false))
    check("줄 간격 화살표 아래로: 150%", para().lineSpacingPercent == 150, "\(String(describing: para().lineSpacing))")
    await stage.run { editor.format(ParaFormat(indent: -15)) }
    try? await Task.sleep(for: .milliseconds(300))
    check("내어쓰기면 너비 칸이 나타남", fields().count == 6 && fields()[2].stringValue == "15", "\(fields().map(\.stringValue))")
    await stage.picture("15-문단 모양")
    // 앱의 창은 판을 열면 여기까지 저절로 넓어진다 (ContentView 의 최소 폭).
    stage.window.setContentSize(CGSize(width: 960, height: 700))
    await stage.settle()
    await stage.picture("16-가장 좁은 창의 모양 판")
    let steppers = stage.controls(NSStepper.self).map { $0.convert($0.bounds, to: nil) }
    let painter = (element("서식 붓", in: stage.window.contentView!)?.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue ?? .null
    let left = stage.window.convertFromScreen(painter).minX, right = steppers.map(\.maxX).max() ?? .infinity
    check("가장 좁은 창에서도 도구 막대와 판이 잘리지 않음", left >= 0 && right <= 960, "왼쪽 \(left) 오른쪽 \(right)")
    await stage.run { editor.showShapePanel(.para) }
    check("같은 쪽을 다시 부르면 닫힘", !editor.isShapePanelVisible)
    var count = 0
    while undo.canUndo, count < 60 { await stage.undoOnce(); count += 1 }
    check("모두 되돌리면 빈 문서 (\(count)번)", editor.selection?.focus.scalarOffset == 0 && char().fontSize == 10, "\(String(describing: char().fontSize))")
    stage.close()
}

/// 목록: 자판과 판, 안내의 단추, 할 일을 실제 입력으로.
func list() async {
    print("— 목록")
    let stage = await Stage(size: CGSize(width: 1180, height: 900))
    let editor = stage.editor
    stage.undo.groupsByEvent = true
    // 앞서 돌린 시험에서 고른 모양이 남아 있지 않게.
    ListDefaults.bullet = "●"
    ListDefaults.numbers = .standard
    editor.isAutoListEnabled = true
    func state() -> ListState { editor.formatState?.list ?? ListState() }
    func type(_ text: String) async { for character in text { await stage.type(String(character)) } }
    let enter = #selector(NSResponder.insertNewline(_:)), tab = #selector(NSResponder.insertTab(_:))
    let backtab = #selector(NSResponder.insertBacktab(_:)), delete = #selector(NSResponder.deleteBackward(_:))
    await stage.click(stage.point(200, 160, page: 0))

    print("— 자동 목록")
    await type("1. ")
    check("\"1. \" 을 치면 번호", state().marker == "1." && state().kind == .number, "\(state())")
    check("  알려 줌", editor.notice?.text.contains("목록으로") == true, "\(String(describing: editor.notice))")
    await stage.key(delete)
    check("바로 ⌫ 이면 친 글자로", state().kind == ListState.Kind.none && stage.pages.inputText.text == "1. ", "\(state()) \(stage.pages.inputText.text)")
    await type("x")
    check("  이어서 쳐도 그대로", stage.pages.inputText.text == "1. x" && state().kind == ListState.Kind.none)
    for _ in 0..<4 { await stage.key(delete) }
    await stage.run { editor.isAutoListEnabled = false }
    await type("1. ")
    check("꺼 두면 바꾸지 않음", state().kind == ListState.Kind.none)
    await stage.run { editor.isAutoListEnabled = true }
    for _ in 0..<3 { await stage.key(delete) }

    // 엔진이 따라오기 전에 몰아서 쳤을 때.
    let burst = { (text: String) in
        for character in text { stage.pages.insertText(String(character), replacementRange: NSRange(location: NSNotFound, length: 0)) }
    }
    await stage.run { burst("1. 빨리 친 글") }
    check("몰아서 쳐도 번호", state().marker == "1." && stage.pages.inputText.text == "빨리 친 글", "\(state().marker ?? "없음") \(stage.pages.inputText.text)")
    await stage.run { editor.perform(.deleteToLineStart) }
    await stage.key(delete)
    await stage.run { burst("1. "); stage.pages.doCommand(by: delete) }
    check("친 것을 바로 지우는 중이면 그대로 둠", state().kind == ListState.Kind.none && stage.pages.inputText.text == "1.", stage.pages.inputText.text)
    for _ in 0..<2 { await stage.key(delete) }

    print("— 자판")
    await type("1. ")
    await stage.type("추진 배경")
    await stage.key(enter)
    await stage.type("현황")
    await stage.key(enter)
    await stage.key(tab)
    check("Tab 이면 가.", state().marker == "가.", "\(state())")
    // 한글 입력기로 조합하는 중에도.
    for step in ["ㅈ", "자", "잘"] { await stage.mark(step) }
    await stage.type("잘")
    await stage.type(" 된 점")
    await stage.key(enter)
    await stage.type("아쉬운 점")
    await stage.key(enter)
    await stage.key(backtab)
    check("⇧Tab 이면 3.", state().marker == "3.", "\(state())")
    await stage.type("계획")
    await stage.key(enter)
    await stage.key(enter)
    check("빈 번호에서 Return 이면 끝", state().kind == ListState.Kind.none)
    await stage.type("보통 글")
    await stage.key(enter)

    print("— 도구 모음과 안내")
    await stage.run { editor.toggleNumbers() }
    check("글 뒤에서는 새 목록", state().marker == "1." && editor.notice?.choice?.action == .list(.continuePrevious), "\(state()) \(String(describing: editor.notice))")
    // 사진을 찍는 사이에 안내가 저절로 사라질 수 있다.
    let joins = editor.notice?.choice
    await stage.picture("17-목록과 안내")
    if let joins { await stage.run { editor.take(joins) } }
    check("안내의 단추로 앞 목록에 이음", state().marker == "4.", "\(state())")
    check("  단추를 누르면 안내가 사라짐", editor.notice == nil)
    await stage.type("넷째")
    await stage.run { editor.chooseNumbers(NumberPreset.all[3]) }
    check("모양을 고르면 그 문단만", state().marker == "①", "\(state())")
    if let choice = editor.notice?.choice { await stage.run { editor.take(choice) } }
    check("안내의 단추로 목록 전체", state().marker == "④", "\(state())")
    await stage.run { editor.toggleNumbers() }
    check("다시 누르면 뗌", state().kind == ListState.Kind.none)
    await stage.run { editor.toggleBullets() }
    check("글머리표", state().bullet == ListDefaults.bullet, "\(state())")

    print("— 할 일")
    await stage.run { editor.toggleToDo() }
    check("할 일", state().checked == false, "\(state())")
    if let caret = editor.caret {
        await stage.key(#selector(NSResponder.moveToBeginningOfParagraph(_:)))
        let left = editor.caret ?? caret
        await stage.click(stage.point(left.x - left.height * 0.8, left.y + left.height / 2, page: left.page))
        check("네모를 누르면 체크", state().checked == true, "\(state())")
        check("  되돌리기 이름", stage.undo.undoActionName == "할 일 체크", stage.undo.undoActionName)
        await stage.undoOnce()
        check("  되돌리면 풀림", state().checked == false, "\(state())")
    }

    print("— 모양 판")
    await stage.key(#selector(NSResponder.moveToBeginningOfDocument(_:)))
    await stage.run { editor.showShapePanel(.list) }
    try? await Task.sleep(for: .milliseconds(400))
    func fields() -> [NSTextField] {
        stage.controls(NSTextField.self).filter { $0.isEditable && $0.convert($0.bounds, to: nil).minX > 850 }
    }
    await stage.picture("18-목록 판")
    check("번호 칸에 지금 번호", fields().first?.stringValue == "1", "\(fields().map(\.stringValue))")
    if let field = fields().first { await stage.fill(field, "5") }
    check("번호 칸에 5", state().marker == "⑤", "\(state())")
    if fields().count > 2 {
        await stage.fill(fields()[1], "(")
        check("앞에 붙일 글", state().marker == "(⑤", "\(state().marker ?? "없음") \(fields().map(\.stringValue))")
        await stage.fill(fields()[2], ")")
    }
    check("뒤에 붙일 글", state().marker == "(⑤)", "\(state().marker ?? "없음") \(fields().map(\.stringValue))")
    stage.window.setContentSize(CGSize(width: 1180, height: 1500))
    await stage.settle()
    await stage.picture("19-목록 판에서 고침")
    stage.window.setContentSize(CGSize(width: 1180, height: 900))
    await stage.settle()
    await stage.run { editor.showShapePanel(.list) }

    print("— 오른쪽 메뉴")
    let menu = ContextMenuBuilder(editor: editor).menu()
    let items = menu.items.first { $0.title == "목록" }?.submenu.map(titles) ?? []
    check("목록 메뉴", items.contains("번호 매기기✓") && items.contains("1번부터 다시 시작"), "\(items)")

    var count = 0
    while stage.undo.canUndo, count < 120 { await stage.undoOnce(); count += 1 }
    let left = await stage.wholeText()
    check("모두 되돌리면 빈 문서 (\(count)번)", left.isEmpty, left)
    stage.close()
}

/// 화면에 있는 SwiftUI 조작 요소를 손쉬운 사용의 이름으로 찾는다. SwiftUI 는 그 기능이 켜져 있을 때만 이름표를 만든다.
func element(_ label: String, in view: NSView) -> NSObject? {
    NSApp.setValue(true, forKey: "accessibilityEnhancedUserInterface")
    func find(_ node: Any, depth: Int) -> NSObject? {
        guard depth < 80, let node = node as? NSObject, node.responds(to: NSSelectorFromString("accessibilityChildren")) else { return nil }
        if (node.value(forKey: "accessibilityLabel") as? String) == label { return node }
        for child in node.value(forKey: "accessibilityChildren") as? [Any] ?? [] {
            if let found = find(child, depth: depth + 1) { return found }
        }
        return nil
    }
    return find(view, depth: 0)
}

/// 스타일: 고르는 창, 모양 판의 목록과 고치기, Return, 오른쪽 메뉴.
func style() async {
    print("— 스타일")
    let stage = await Stage(size: CGSize(width: 1180, height: 900))
    let editor = stage.editor
    stage.undo.groupsByEvent = true
    func state() -> StyleState { editor.formatState?.style ?? StyleState() }
    func named(_ name: String) -> StyleInfo? { editor.styleSheet?.styles.first { $0.name == name } }
    func press(_ label: String, in view: NSView? = nil) async {
        guard let found = element(label, in: view ?? stage.window.contentView!) else { return check("‘\(label)’ 단추", false, "못 찾음") }
        await stage.run { _ = found.perform(NSSelectorFromString("accessibilityPerformPress")) }
        try? await Task.sleep(for: .milliseconds(150))
        await stage.settle()
    }
    let enter = #selector(NSResponder.insertNewline(_:))
    await stage.settle()
    check("문서를 열면 스타일 목록을 읽음", named("바탕글") != nil && named("개요 1") != nil, "\(editor.styleSheet?.styles.map(\.name) ?? [])")
    await stage.click(stage.point(200, 160, page: 0))
    await stage.type("보고서 제목")
    _ = element("스타일", in: stage.window.contentView!)
    await stage.settle()
    let menu = element("스타일", in: stage.window.contentView!)?.value(forKey: "accessibilityValue") as? String
    check("도구 모음에 지금 스타일", menu == "바탕글", menu ?? "없음")

    print("— 고르는 창")
    func picker(_ name: String, _ work: (NSView) async -> Void) async {
        var isPresented = true
        let host = NSHostingView(rootView: StylePicker(editor: editor, isPresented: Binding(get: { isPresented }, set: { isPresented = $0 }))
            .background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -6000, y: -4000), size: host.fittingSize),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        window.contentView = host
        window.orderBack(nil)
        _ = element("", in: host)
        try? await Task.sleep(for: .milliseconds(250))
        await stage.picture(name, of: host)
        await work(host)
        window.close()
    }
    await picker("22-스타일 고르기") { await press("문서 제목, 문단 스타일", in: $0) }
    check("추천 스타일을 누르면 바로 그 모양", state().name == "문서 제목" && editor.formatState?.char.fontSize?.points == 22, "\(state())")
    await stage.key(#selector(NSResponder.moveToEndOfParagraph(_:)))
    await stage.key(enter)
    check("Return 뒤에는 바탕글", state().name == "바탕글", "\(state())")
    await stage.type("보고서의 첫 문단이다. 중요한 말이 여기 있다.")
    await stage.key(enter)
    await stage.type("추진 배경")
    await stage.run { editor.style(.add(StylePreset.all.first { $0.style.name == "큰 제목" }!.style)) }
    await stage.key(#selector(NSResponder.moveToEndOfParagraph(_:)))
    await stage.key(enter)
    await stage.type("배경을 적는다.")
    await stage.key(enter)
    await stage.type("추진 계획")
    await picker("23-스타일 고르기 (쓰는 것이 늘어남)") { await press("큰 제목, 문단 스타일", in: $0) }
    check("쓰던 스타일도 누르면 붙음", state().name == "큰 제목" && named("큰 제목")?.uses == 2, "\(state()) \(named("큰 제목")?.uses ?? -1)")

    print("— 모양 판")
    await stage.run { editor.showShapePanel(.style) }
    try? await Task.sleep(for: .milliseconds(400))
    await stage.picture("24-스타일 판")
    await stage.key(#selector(NSResponder.moveToBeginningOfParagraph(_:)))
    await stage.key(#selector(NSResponder.moveToEndOfParagraphAndModifySelection(_:)))
    await stage.run { editor.format(CharFormat(textColor: "#1F4E79")) }
    check("모양을 바꾸면 스타일과 다름", state().isChanged, "\(state())")
    await stage.picture("25-스타일과 다른 문단")
    await press("이 모양으로 스타일 바꾸기")
    check("이 모양으로 스타일 바꾸기", named("큰 제목")?.char.textColor?.uppercased() == "#1F4E79" && !state().isChanged, "\(state())")
    check("  함께 바뀐 수를 알려 줌", editor.notice?.text.contains("2개") == true, "\(String(describing: editor.notice))")
    await stage.run { editor.format(CharFormat(italic: true)) }
    await press("스타일대로 되돌리기")
    check("스타일대로 되돌리기", editor.formatState?.char.italic == false && !state().isChanged)

    print("— 스타일 고치기")
    await press("‘큰 제목’ 스타일 고치기")
    check("고치는 화면으로", editor.editedStyle == named("큰 제목")?.id, "\(String(describing: editor.editedStyle))")
    func fields() -> [NSTextField] {
        stage.controls(NSTextField.self).filter { $0.isEditable && $0.convert($0.bounds, to: nil).minX > 850 }
    }
    try? await Task.sleep(for: .milliseconds(300))
    if let name = fields().first { await stage.fill(name, "장 제목") }
    check("이름 바꾸기", named("장 제목") != nil && state().name == "장 제목", "\(fields().map(\.stringValue)) \(state())")
    if let size = fields().first(where: { $0.stringValue == "16" }) { await stage.fill(size, "18") }
    check("크기를 바꾸면 쓰는 문단이 모두 바뀜", named("장 제목")?.char.fontSize?.points == 18 && editor.formatState?.char.fontSize?.points == 18,
          "\(fields().map(\.stringValue))")
    stage.window.setContentSize(CGSize(width: 1180, height: 1300))
    await stage.settle()
    await stage.picture("26-스타일 고치기")
    stage.window.setContentSize(CGSize(width: 1180, height: 900))
    await stage.settle()
    await press("스타일 목록")
    check("목록으로 돌아감", editor.editedStyle == nil)
    await stage.run { editor.showShapePanel(.style) }

    print("— 따로 꾸민 글자와 오른쪽 메뉴")
    await stage.key(#selector(NSResponder.moveToBeginningOfDocument(_:)))
    await stage.key(#selector(NSResponder.moveDown(_:)))
    let text = stage.pages.inputText.text, start = text.unicodeScalars.count - " 말이 여기 있다.".unicodeScalars.count - 3
    await stage.key(#selector(NSResponder.moveToBeginningOfParagraph(_:)))
    for _ in 0..<start { await stage.key(#selector(NSResponder.moveRight(_:))) }
    for _ in 0..<3 { await stage.key(#selector(NSResponder.moveRightAndModifySelection(_:))) }
    await stage.run { editor.toggle(\.bold) }
    await stage.key(#selector(NSResponder.moveLeft(_:)))
    await stage.run { editor.style(.add(StylePreset.all.first { $0.style.name == "인용" }!.style)) }
    await stage.run { editor.style(.apply(named("인용")!.id)) }
    check("한 번 더 누르면 모두 맞출지 물음", editor.notice?.choice?.title == "모두 스타일대로", "\(String(describing: editor.notice))")
    let matchesAll = editor.notice?.choice
    await stage.picture("27-따로 꾸민 글자")
    if let matchesAll { await stage.run { editor.take(matchesAll) } }
    check("  누르면 모두 맞춤", !state().hasEmphasis, "\(state())")
    let items = ContextMenuBuilder(editor: editor).menu().items.first { $0.title == "스타일" }?.submenu.map(titles) ?? []
    check("오른쪽 메뉴에 쓰는 스타일", items.contains("인용✓") && items.contains("장 제목") && !items.contains("개요 1"), "\(items)")
    expectShortcuts(editor)

    var count = 0
    while stage.undo.canUndo, count < 120 { await stage.undoOnce(); count += 1 }
    let left = await stage.wholeText()
    check("모두 되돌리면 빈 문서 (\(count)번)", left.isEmpty && named("인용") == nil && named("바탕글") != nil, left)
    stage.close()
}

private func expectShortcuts(_ editor: DocumentEditor) {
    check("단축키는 목록의 차례대로", (0..<11).map { StyleShortcut.label($0) ?? "-" } == ["⌃1", "⌃2", "⌃3", "⌃4", "⌃5", "⌃6", "⌃7", "⌃8", "⌃9", "⌃0", "-"])
    let menu = NSHostingMenu(rootView: StyleMenuItems(editor: editor))
    menu.update()
    let f6 = menu.items.first { $0.title == "스타일…" }
    check("서식 메뉴의 스타일은 F6", f6?.keyEquivalent.unicodeScalars.first.map { Int($0.value) } == NSF6FunctionKey && f6?.keyEquivalentModifierMask.isDisjoint(with: [.command, .option, .control]) == true,
          "\(menu.items.map { ($0.title, $0.keyEquivalent.unicodeScalars.map(\.value)) })")
    let apply = menu.items.first { $0.title == "스타일 입히기" }?.submenu
    apply?.update()
    let first = apply?.items.first
    check("  첫 스타일은 ⌃1", first?.title == "바탕글" && first?.keyEquivalent == "1" && first?.keyEquivalentModifierMask.contains(.control) == true,
          "\(apply.map(titles) ?? [])")
}

final class MenuProbe: NSObject {
    var action: () -> Void = {}
    @objc func fire() { action() }
}

/// 원래 있던 문서에서 표를 누르고 도구 막대·블록이 맞게 보이는지.
func openDocument(_ url: URL) async {
    print("— \(url.lastPathComponent)")
    guard let data = try? Data(contentsOf: url) else { return check("읽기", false) }
    let stage = await Stage(data: data, size: CGSize(width: 1000, height: 900))
    let editor = stage.editor
    check("\(editor.pageSizes.count)쪽 열기", editor.isReady && !editor.pageSizes.isEmpty)
    // 쪽마다 눌러 보며 커서가 표에 들어가는 자리를 찾는다.
    search: for page in 0..<min(editor.pageSizes.count, 12) {
        editor.goToPage(page + 1)
        await stage.settle()
        for y in stride(from: 150.0, to: editor.pageSizes[page].height - 100, by: 60) {
            for x in [180.0, 400] {
                let point = stage.point(x, y, page: page)
                stage.pages.scrollToVisible(CGRect(origin: point, size: .zero).insetBy(dx: -40, dy: -120))
                await stage.click(point)
                guard let table = editor.table, table.info.rowCount * table.info.colCount > 3 else { continue }
                print("  \(page + 1)쪽 표 \(table.info.rowCount)×\(table.info.colCount)")
                await stage.picture("20-\(url.deletingPathExtension().lastPathComponent)")
                // 화면에 보이는 셀 가운데 가장 먼 셀까지
                let start = table.info.caretCell
                let visible = table.rects.map { ($0, stage.point($0.cgRect.midX, $0.cgRect.midY, page: $0.pageIndex)) }
                    .filter { stage.pages.visibleRect.insetBy(dx: 70, dy: 20).contains($0.1) }
                guard let far = visible.max(by: {
                    abs($0.0.row - start.row) + abs($0.0.col - start.col) < abs($1.0.row - start.row) + abs($1.0.col - start.col)
                }) else { continue }
                await stage.click(far.1, modifiers: .shift)
                check("⇧클릭으로 블록 \(start.row),\(start.col) → \(far.0.row),\(far.0.col)", editor.table?.block != nil)
                await stage.picture("21-\(url.deletingPathExtension().lastPathComponent)-블록")
                break search
            }
        }
    }
    stage.close()
}

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
Task {
    switch section {
    case "edit": await tableEditing()
    case "keys": await keys()
    case "clipboard": await clipboard()
    case "saving": await saving()
    case "panels":
        await picker()
        await panels()
        await cards()
    case "shape": await shape()
    case "list": await list()
    case "style": await style()
    default: await openDocument(URL(fileURLWithPath: section))
    }
    print(failures == 0 ? "모두 통과" : "실패 \(failures)개")
    exit(failures == 0 ? 0 : 1)
}
app.run()
