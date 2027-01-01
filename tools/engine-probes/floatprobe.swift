import CoreGraphics
import Foundation
setvbuf(stdout, nil, _IONBF, 0)

// 종이에 고정한 표와 글을 따라 흐르는 표가 섞인 문서를 확인한다: 겹치는 표가 없는지, 눌러서 편집하고 되돌려도
// 자리가 그대로인지, 표가 쪽보다 길어져도 나뉘는지, 저장했다 열어도 같은지.
// 사용법: floatprobe <문서>            편집 시험
//         floatprobe <문서> geom       표와 글줄의 자리만 찍는다 (tools/float-cases 가 규칙과 견주는 데 쓴다)
//         floatprobe - base <출력>     빈 문서에 표 하나를 넣은 HWPX (시험 문서의 틀)
let arguments = CommandLine.arguments
guard arguments.count > 1 else {
    print("floatprobe <문서> [geom] | floatprobe - base <출력.hwpx>")
    exit(2)
}

var failures = 0
func check(_ label: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
    if !ok { failures += 1 }
    print(ok ? "✅" : "❌", label, ok ? "" : detail())
}

/// 편집 층이 쓰는 엔진 세션을 시험에서도 들여다본다.
final class SharedEngine: DocumentEngine {
    let inner = RhwpEngine()
    private(set) var session: (any DocumentSession)!
    var name: String { inner.name }

    func openSession(data: Data, password: String?) throws -> any DocumentSession {
        session = try inner.openSession(data: data, password: password)
        return session
    }

    func exportPDF(input: URL, output: URL, page: Int?) throws {
        try inner.exportPDF(input: input, output: output, page: page)
    }
}

/// 한 쪽에 놓인 표(또는 나뉜 표의 조각).
struct Frame: Equatable, CustomStringConvertible {
    var paragraph: Int
    var control: Int
    var page: Int
    var rect: CGRect

    var description: String {
        String(format: "표 %d.%d %d쪽 %.0f~%.0f", paragraph, control, page + 1, rect.minY, rect.maxY)
    }
}

final class Desk {
    let engine = SharedEngine()
    let editor: EditingSession
    private(set) var last: EditSnapshot!
    private var steps = 0
    private(set) var paragraphCount = 0

    init(data: Data) throws {
        editor = try EditingSession(engine: engine, data: data)
        while (try? engine.session.caretRect(for: place(paragraphCount))) != nil { paragraphCount += 1 }
    }

    func place(_ paragraph: Int, _ path: [CellPathEntry] = []) -> TextPosition {
        TextPosition(section: 0, paragraph: UInt32(paragraph), scalarOffset: 0, cellPath: path)
    }

    func cell(_ paragraph: Int, _ control: Int, _ cell: Int) -> TextPosition {
        place(paragraph, [CellPathEntry(control: UInt32(control), cell: UInt32(cell), paragraph: 0)])
    }

    @discardableResult
    func run(_ intent: EditIntent) throws -> EditSnapshot {
        last = try editor.perform(intent)
        steps += last.historyEntries
        return last
    }

    func undoAll() throws {
        while steps > 0 {
            last = try editor.perform(.undo)
            steps -= 1
        }
    }

    /// 본문 첫 구역의 표마다 쪽별 자리.
    func frames() throws -> [Frame] {
        var frames: [Frame] = []
        for paragraph in 0..<paragraphCount {
            for control in 0..<16 {
                let position = cell(paragraph, control, 0)
                guard (try? engine.session.tableInfo(at: position)) != nil else { continue }
                for page in 0..<editor.pageCount {
                    let cells = (try? engine.session.tableGeometry(at: position, page: page)) ?? []
                    guard let first = cells.first else { continue }
                    frames.append(Frame(paragraph: paragraph, control: control, page: page,
                                        rect: cells.dropFirst().reduce(first.cgRect) { $0.union($1.cgRect) }))
                }
            }
        }
        return frames
    }
}

/// 같은 쪽에서 겹친 표의 짝. `settled` 는 처음 자리에 그대로 있는 표다. 커진 고정 표와 다른 고정 표는 한컴에서도 겹치므로
/// 둘 다 제자리면 세지 않는다.
func overlaps(_ frames: [Frame], settled: [Frame] = []) -> [String] {
    func isSettled(_ frame: Frame) -> Bool {
        settled.contains {
            ($0.paragraph, $0.control, $0.page) == (frame.paragraph, frame.control, frame.page) && abs($0.rect.minY - frame.rect.minY) < 0.6
        }
    }
    var found: [String] = []
    for (index, first) in frames.enumerated() {
        for second in frames[(index + 1)...] where first.page == second.page && !(isSettled(first) && isSettled(second)) {
            let shared = first.rect.intersection(second.rect)
            if !shared.isNull, shared.width > 1, shared.height > 1 { found.append("\(first) ↔ \(second)") }
        }
    }
    return found
}

func isSame(_ a: [Frame], _ b: [Frame]) -> Bool {
    a.count == b.count && zip(a, b).allSatisfy { first, second in
        (first.paragraph, first.control, first.page) == (second.paragraph, second.control, second.page)
            && abs(first.rect.minX - second.rect.minX) < 0.6 && abs(first.rect.minY - second.rect.minY) < 0.6
            && abs(first.rect.maxX - second.rect.maxX) < 0.6 && abs(first.rect.maxY - second.rect.maxY) < 0.6
    }
}

func makeBase(_ output: URL) throws {
    let desk = try Desk(data: Data())
    try desk.run(.table(.insert(rows: 1, cols: 1, texts: [])))
    let save = try desk.editor.prepareSave(as: .hwpx)
    try save.data.write(to: output)
    print("만듦", output.path)
}

func printGeometry(_ data: Data) throws {
    let desk = try Desk(data: data)
    let mm = 25.4 / 96.0
    for frame in try desk.frames() {
        print(String(format: "table %d %d %d %.2f %.2f %.2f %.2f", frame.page + 1, frame.paragraph, frame.control,
                     frame.rect.minX * mm, frame.rect.minY * mm, frame.rect.maxX * mm, frame.rect.maxY * mm))
    }
    for paragraph in 0..<desk.paragraphCount {
        // 글자마다 커서 자리를 물어 줄을 가린다. 빈 문단은 찍지 않는다.
        var position = desk.place(paragraph)
        try desk.run(.select(.caret(at: position)))
        let length = try desk.engine.session.inputText(revision: desk.editor.revision).text.count
        var previous: (page: Int, y: Double)?
        for offset in 0..<max(length, 0) {
            position.scalarOffset = UInt32(offset)
            guard let caret = try desk.engine.session.caretRect(for: position) else { continue }
            if let previous, previous.page == caret.page, abs(previous.y - caret.y) < 1 { continue }
            previous = (caret.page, caret.y)
            print(String(format: "line %d %d %.2f", caret.page + 1, paragraph, caret.y * mm))
        }
    }
    print("pages", desk.editor.pageCount)
}

func editDocument(_ data: Data) throws {
    let desk = try Desk(data: data)
    let original = try desk.frames()
    let pages = desk.editor.pageCount
    print("— \(pages)쪽, 표 \(Set(original.map { [$0.paragraph, $0.control] }).count)개")
    original.forEach { print("   ", $0) }
    let known = overlaps(original)
    check("처음부터 겹친 표가 없음", known.isEmpty, known.joined(separator: " / "))

    /// 편집한 뒤 새로 겹친 표가 없고, 되돌리면 처음과 같은지.
    func edit(_ label: String, keepsFrames: Bool = false, _ work: () throws -> Void) throws {
        try work()
        let after = try desk.frames()
        let crossed = overlaps(after, settled: original).filter { !known.contains($0) }
        check("\(label): 겹치지 않음", crossed.isEmpty, crossed.joined(separator: " / "))
        // "쪽 경계에서 나누지 않음"인 표는 한컴에서도 쪽 아래로 넘친다. 나뉘는 표가 넘치면 이상한 것이다.
        let split = Set(after.filter { frame in after.contains { $0.paragraph == frame.paragraph && $0.control == frame.control && $0.page != frame.page } }
            .map { [$0.paragraph, $0.control] })
        if keepsFrames {
            check("\(label): 표가 제자리", isSame(after, original), "\(after)")
        }
        for frame in after where frame.rect.maxY > (try desk.engine.session.pageMetrics(frame.page)).footerArea.y + 1 {
            if split.contains([frame.paragraph, frame.control]) {
                check("\(label): 나뉜 표가 쪽 안에 있음", false, "\(frame)")
            } else {
                print("   ℹ️ \(label): 나누지 않는 표가 쪽을 넘침 —", frame)
            }
        }
        try desk.undoAll()
        let restored = try desk.frames()
        check("\(label): 되돌리면 그대로", isSame(restored, original) && desk.editor.pageCount == pages, "\(restored)")
    }

    for frame in original {
        let cells = try desk.engine.session.tableGeometry(at: desk.cell(frame.paragraph, frame.control, 0), page: frame.page)
        guard let target = cells.max(by: { $0.w * $0.h < $1.w * $1.h }) else { continue }
        let name = "\(frame.page + 1)쪽 표 \(frame.paragraph).\(frame.control)"
        try desk.run(.click(page: frame.page, x: target.x + target.w / 2, y: target.y + target.h / 2, extend: false))
        let hit = desk.last.selection?.focus
        check("\(name) 를 누르면 그 셀", hit?.paragraph == UInt32(frame.paragraph) && hit?.cellPath.first?.control == UInt32(frame.control)
              && hit?.cellPath.first?.cell == UInt32(target.cellIdx), "\(String(describing: hit))")
        let caret = try hit.flatMap { try desk.engine.session.caretRect(for: $0) }
        check("\(name) 의 커서가 셀 안에", caret.map { $0.page == frame.page && target.cgRect.insetBy(dx: -2, dy: -2).contains(CGPoint(x: $0.x, y: $0.y)) } ?? false,
              "\(String(describing: caret)) \(target.cgRect)")
        try edit("\(name) 에 글자") { try desk.run(.insert("가")) }
        try edit("\(name) 에 줄 셋") {
            try desk.run(.click(page: frame.page, x: target.x + target.w / 2, y: target.y + target.h / 2, extend: false))
            for _ in 0..<3 { try desk.run(.command(.splitParagraph)) }
        }
        try edit("\(name) 에 줄 12개 추가") {
            try desk.run(.click(page: frame.page, x: target.x + target.w / 2, y: target.y + target.h / 2, extend: false))
            try desk.run(.table(.insertRows(below: true, count: 12, enter: false)))
        }
    }
    for paragraph in Set(original.map(\.paragraph)).sorted().prefix(3) {
        try edit("표가 매달린 문단 \(paragraph) 에 글") {
            try desk.run(.select(.caret(at: desk.place(paragraph))))
            for character in "머리글" { try desk.run(.insert(String(character))) }
        }
        try edit("표가 매달린 문단 \(paragraph) 에 여러 줄") {
            try desk.run(.select(.caret(at: desk.place(paragraph))))
            try desk.run(.insert(String(repeating: "여러 줄이 되는 긴 글이 표를 만나면 어디로 가는지 본다. ", count: 8)))
        }
    }

    for format in [DocumentFormat.hwp, .hwpx] {
        let save = try desk.editor.prepareSave(as: format)
        try desk.editor.acknowledgeSave(save)
        let reopened = try Desk(data: save.data)
        let frames = try reopened.frames()
        check("\(format) 로 저장했다 열어도 그대로", isSame(frames, original) && reopened.editor.pageCount == pages, "\(frames)")
    }
}

do {
    try EngineThread.shared.sync {
        if arguments.count > 3, arguments[2] == "base" {
            try makeBase(URL(fileURLWithPath: arguments[3]))
        } else {
            let data = try Data(contentsOf: URL(fileURLWithPath: arguments[1]))
            if arguments.count > 2, arguments[2] == "geom" {
                try printGeometry(data)
            } else {
                try editDocument(data)
                print(failures == 0 ? "모두 통과" : "실패 \(failures)개")
            }
        }
    }
} catch {
    check("시험이 중간에 멈춤", false, "\(error)")
}
exit(failures == 0 ? 0 : 1)
