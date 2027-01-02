import AppKit
import Foundation
setvbuf(stdout, nil, _IONBF, 0)

// 고친 뒤의 쪽 나눔을 앱의 편집 층(EditingSession)으로 확인한다.
// 파일에서 연 문서의 여러 곳에서 글을 늘리고 줄인 다음
//   - 화면의 모든 쪽이 저장했다 다시 연 것과 같은지,
//   - 반쯤 빈 쪽이 생기지 않는지 (파일에 적힌 옛 쪽 시작을 그대로 따르면 생긴다),
//   - 되돌리면 처음 화면과 같은지
// 를 본다. 문서를 주지 않으면 여러 쪽짜리 새 문서를 HWP 와 HWPX 로 저장한 것에서 본다.
// 사용법: flowprobe [문서] [달라진 쪽의 그림을 남길 폴더]

var failures = 0
func check(_ label: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
    if !ok { failures += 1 }
    print(ok ? "✅" : "❌", label, ok ? "" : detail())
}

let arguments = CommandLine.arguments
let pictures = arguments.count > 2 ? URL(fileURLWithPath: arguments[2]) : nil
/// 한 문서에서 견줄 쪽 수.
let pageLimit = 14

// MARK: - 그림

struct Shot {
    let image: CGImage
    private let ink: [Bool]

    init(_ image: CGImage) {
        self.image = image
        let size = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        var gray = [UInt8](repeating: 255, count: image.width * image.height)
        let context = CGContext(data: &gray, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(size)
        context.draw(image, in: size)
        ink = gray.map { $0 < 150 }
    }

    /// 쪽에서 글이 내려온 데까지 (0…1). 쪽 번호가 놓이는 아래 여백은 보지 않는다.
    var filled: Double {
        let last = Int(Double(image.height) * 0.915)
        let bottom = (0..<last).reversed().first { row in (0..<image.width).contains { ink[row * image.width + $0] } }
        return Double(bottom ?? 0) / Double(image.height)
    }

    /// 2px 안에 짝이 없는 잉크의 비율(%). 한두 점 밀린 것은 같은 것으로 본다.
    func difference(from other: Shot) -> Double {
        guard image.width == other.image.width, image.height == other.image.height else { return 100 }
        let (near, otherNear) = (spread(), other.spread())
        var (alone, total) = (0, 1)
        for index in ink.indices {
            if ink[index] { total += 1; if !otherNear[index] { alone += 1 } }
            if other.ink[index] { total += 1; if !near[index] { alone += 1 } }
        }
        return Double(alone) / Double(total) * 100
    }

    private func spread() -> [Bool] {
        let (width, height) = (image.width, image.height)
        var wide = [Bool](repeating: false, count: ink.count), result = wide
        for y in 0..<height {
            for x in 0..<width where ink[y * width + x] {
                for near in max(0, x - 2)...min(width - 1, x + 2) { wide[y * width + near] = true }
            }
        }
        for y in 0..<height {
            for x in 0..<width where wide[y * width + x] {
                for near in max(0, y - 2)...min(height - 1, y + 2) { result[near * width + x] = true }
            }
        }
        return result
    }

    func write(_ name: String) {
        guard let pictures else { return }
        let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        try? data?.write(to: pictures.appendingPathComponent(name + ".png"))
    }
}

func shots(_ desk: EditingSession) throws -> [Shot] {
    try (0..<min(desk.pageCount, pageLimit)).map { Shot(try desk.render(page: $0, scale: 0.6).image) }
}

// MARK: - 견주기

struct Worst {
    var gap = 0.0
    var place = ""

    mutating func add(_ gap: Double, _ place: String) -> Bool {
        guard gap > self.gap else { return false }
        (self.gap, self.place) = (gap, place)
        return true
    }

    var text: String { String(format: "%.1f%% %@", gap, place) }
}

let edits: [(name: String, intents: [EditIntent])] = [
    ("Return 한 번", [.command(.splitParagraph)]),
    ("Return 네 번", Array(repeating: .command(.splitParagraph), count: 4)),
    ("긴 글", [.insert(String(repeating: "쪽이 바뀌어도 글은 이어진다. ", count: 18))]),
    ("지우기", [.command(.paragraphEnd(extend: true)), .command(.deleteBackward)]),
]

/// `fullness` 를 주면 마지막 쪽을 뺀 모든 쪽이 그만큼 차 있어야 한다.
func flow(_ name: String, _ data: Data, as format: DocumentFormat, fullness: Double? = nil) throws {
    let first = try EditingSession(engine: RhwpEngine(), data: data)
    let clean = try shots(first), cleanCount = first.pageCount
    first.close()
    func sparse(_ pages: [Shot], count: Int) -> Int {
        pages.enumerated().count { $0.offset < count - 1 && $0.element.filled < fullness ?? 0.45 }
    }
    let allowed = sparse(clean, count: cleanCount)
    var (reopened, undone, sparsest, count) = (Worst(), Worst(), "", 0)
    for paragraph in [UInt32(2), 5, 9, 14, 20, 31, 45, 70, 110] {
        for edit in edits {
            let desk = try EditingSession(engine: RhwpEngine(), data: data)
            defer { desk.close() }
            let start = TextPosition(section: 0, paragraph: paragraph, scalarOffset: 0, cellPath: [])
            guard (try? desk.perform(.select(.caret(at: start)))) != nil else { continue }
            let entries = edit.intents.map { (try? desk.perform($0))?.historyEntries ?? 0 }.reduce(0, +)
            guard entries > 0 else { continue }
            count += 1
            let place = "문단 \(paragraph) \(edit.name)"
            let now = try shots(desk), pages = desk.pageCount
            let save = try desk.prepareSave(as: format)
            try desk.acknowledgeSave(save)
            let other = try EditingSession(engine: RhwpEngine(), data: save.data)
            defer { other.close() }
            if other.pageCount != pages { _ = reopened.add(100, "\(place): \(pages)쪽이 \(other.pageCount)쪽으로") }
            for (page, (shown, saved)) in zip(now, try shots(other)).enumerated()
            where reopened.add(shown.difference(from: saved), "\(place), \(page + 1)쪽") {
                shown.write("\(name)-화면")
                saved.write("\(name)-다시 연 것")
            }
            if sparse(now, count: pages) > allowed, sparsest.isEmpty {
                sparsest = "\(place): " + now.map { String(format: "%.0f%%", $0.filled * 100) }.joined(separator: " ")
                for (page, shot) in now.enumerated() { shot.write("\(name)-빈 쪽 \(page + 1)") }
            }
            for _ in 0..<entries { _ = try desk.perform(.undo) }
            if desk.pageCount != cleanCount { _ = undone.add(100, "\(place): \(cleanCount)쪽이 \(desk.pageCount)쪽으로") }
            for (page, (shown, before)) in zip(try shots(desk), clean).enumerated()
            where undone.add(shown.difference(from: before), "\(place), \(page + 1)쪽") {
                shown.write("\(name)-되돌린 것")
            }
        }
    }
    print("— \(name): \(cleanCount)쪽, \(count)번 고침")
    check("저장했다 다시 열어도 같은 화면", reopened.gap <= 1, reopened.text)
    if fullness != nil {
        check("쪽이 비지 않음", sparsest.isEmpty, sparsest)
    } else if !sparsest.isEmpty {
        print("ℹ️ 반 넘게 빈 쪽이 늘었음. 쪽 나누기 앞이면 그럴 수 있음:", sparsest)
    }
    check("되돌리면 처음 화면", undone.gap <= 1, undone.text)
}

// MARK: - 새 문서

/// 위 간격이 있는 제목, 여러 줄 문단, 글자처럼 놓인 표가 섞인 문서.
func longDocument(as format: DocumentFormat) throws -> Data {
    let desk = try EditingSession(engine: RhwpEngine(), data: Data())
    defer { desk.close() }
    _ = try desk.perform(.select(.caret(at: .documentStart)))
    let body = "쪽이 넘어갈 만큼 길게 적는다. 앞에서 글을 늘리면 뒤의 줄들이 다음 쪽으로 밀리고, 줄이면 다시 올라와야 한다. 한글처럼 빈 자리 없이 채운다."
    for part in 1...24 {
        _ = try desk.perform(.insert("제목 \(part)"))
        _ = try desk.perform(.paraFormat(ParaFormat(spacingBefore: 12)))
        _ = try desk.perform(.charFormat(CharFormat(bold: true, fontSize: 14)))
        for text in [body, body + " " + body, body] {
            _ = try desk.perform(.command(.splitParagraph))
            _ = try desk.perform(.paraFormat(ParaFormat(spacingBefore: 0)))
            _ = try desk.perform(.charFormat(CharFormat(bold: false, fontSize: 10)))
            _ = try desk.perform(.insert(text))
        }
        _ = try desk.perform(.command(.splitParagraph))
        if part % 5 == 0 {
            _ = try desk.perform(.pasteCells([["항목", "값"], ["하나", "1"], ["둘", "2"]]))
            _ = try desk.perform(.command(.documentEnd(extend: false)))
            _ = try desk.perform(.command(.splitParagraph))
        }
    }
    let save = try desk.prepareSave(as: format)
    try desk.acknowledgeSave(save)
    return save.data
}

try EngineThread.shared.sync {
    if arguments.count > 1 {
        let url = URL(fileURLWithPath: arguments[1])
        let isHwpx = url.pathExtension.lowercased() == "hwpx"
        try flow(url.deletingPathExtension().lastPathComponent, try Data(contentsOf: url), as: isHwpx ? .hwpx : .hwp)
    } else {
        for (name, format) in [("새 문서 HWP", DocumentFormat.hwp), ("새 문서 HWPX", .hwpx)] {
            try flow(name, try longDocument(as: format), as: format, fullness: 0.8)
        }
    }
    print(failures == 0 ? "모두 통과" : "실패 \(failures)개")
    exit(failures == 0 ? 0 : 1)
}
