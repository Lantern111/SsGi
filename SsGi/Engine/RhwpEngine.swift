#if canImport(CRhwpNative)
import CoreGraphics
import CRhwpNative
import Foundation

/// rhwp 네이티브 C ABI(`rhwp_native_ffi.h`) 위에 얹은 문서 엔진.
///
/// 모든 호출은 JSON 문자열을 돌려주고, 그 문자열은 `rhwp_string_free`로 풀어야 한다.
/// 렌더링·저장 결과 바이트는 별도 버퍼 핸들로 오며 `rhwp_session_buffer_release`로 푼다.
nonisolated struct RhwpEngine: DocumentEngine {
    let name = "rhwp"

    func openSession(data: Data, password: String?) throws -> any DocumentSession {
        let passwordData = Data((password ?? "").utf8)
        let response = try data.withUnsafeBytes { document in
            try passwordData.withUnsafeBytes { secret in
                try RhwpFFI.call {
                    rhwp_session_open(
                        document.bindMemory(to: UInt8.self).baseAddress, document.count,
                        secret.bindMemory(to: UInt8.self).baseAddress, secret.count
                    )
                }
            }
        }
        guard let handle = (response.object["handle"] as? NSNumber)?.uint64Value else {
            throw RhwpError.invalidResponse
        }
        return RhwpSession(handle: handle)
    }

    func exportPDF(input: URL, output: URL, page: Int?) throws {
        _ = try input.path.withCString { inputPath in
            try output.path.withCString { outputPath in
                try RhwpFFI.call { rhwp_export_pdf_direct(inputPath, outputPath, Int32(page ?? -1)) }
            }
        }
    }
}

nonisolated final class RhwpSession: DocumentSession {
    private let handle: UInt64
    private var isClosed = false

    init(handle: UInt64) {
        self.handle = handle
    }

    // MARK: - 조회·렌더링

    func info() throws -> DocumentInfo {
        try request(["op": "info"]).decode(DocumentInfo.self)
    }

    func pageSize(_ index: Int) throws -> CGSize {
        struct Response: Decodable {
            struct Size: Decodable { var width: Double; var height: Double }
            var size: Size
        }
        let size = try request(["op": "pageSize", "page": index]).decode(Response.self).size
        return CGSize(width: size.width, height: size.height)
    }

    func renderPage(_ index: Int, scale: CGFloat) throws -> CGImage {
        let frame = try request(["op": "render", "page": index, "scale": Double(scale)]).object
        let buffer = try frame.uint64("buffer")
        defer { RhwpFFI.releaseBuffer(buffer) }

        let width = try frame.int("width")
        let height = try frame.int("height")
        let stride = try frame.int("stride")
        let pixels = try RhwpFFI.copyBuffer(buffer, byteLength: try frame.int("byteLength"))

        // rgba8Premultiplied, sRGB: 메모리 순서 R,G,B,A
        guard let provider = CGDataProvider(data: pixels as CFData),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(
                  width: width, height: height,
                  bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: stride,
                  space: colorSpace,
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
                      .union(.byteOrder32Big),
                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
              )
        else {
            throw RhwpError.invalidResponse
        }
        return image
    }

    func hitTest(page: Int, x: Double, y: Double) throws -> HitTestResult {
        struct Response: Decodable { var hit: HitTestResult }
        return try request(["op": "hitTest", "page": page, "x": x, "y": y]).decode(Response.self).hit
    }

    func caretRect(for position: TextPosition, atLineEnd: Bool) throws -> CaretRect? {
        struct Response: Decodable { var caret: CaretRect? }
        return try request(["op": "caret", "position": try JSON.object(position), "lineEnd": atLineEnd])
            .decode(Response.self).caret
    }

    func selectionRects(for selection: TextSelection) throws -> [SelectionRect] {
        struct Response: Decodable { var rects: [SelectionRect] }
        return try request(["op": "selectionRects", "selection": try JSON.object(selection)])
            .decode(Response.self).rects
    }

    // MARK: - 편집

    func beginEdit(selection: TextSelection, revision: UInt64) throws -> EditOutcome {
        try edit(["op": "beginEdit", "selection": try JSON.object(selection), "expectedRevision": revision])
    }

    func setSelection(_ selection: TextSelection, atLineEnd: Bool, revision: UInt64) throws -> EditOutcome {
        try edit([
            "op": "setSelection", "selection": try JSON.object(selection), "lineEnd": atLineEnd,
            "expectedRevision": revision,
        ])
    }

    func selection(of unit: SelectionUnit, at position: TextPosition) throws -> TextSelection {
        struct Response: Decodable { var selection: TextSelection }
        return try request(["op": "selectionUnit", "position": try JSON.object(position), "unit": unit.rawValue])
            .decode(Response.self).selection
    }

    func replaceSelection(with text: String, revision: UInt64) throws -> EditOutcome {
        try edit(["op": "replaceSelection", "text": text, "expectedRevision": revision])
    }

    func pasteText(_ text: String, revision: UInt64) throws -> EditOutcome {
        try edit(["op": "pasteText", "text": text, "expectedRevision": revision])
    }

    func beginComposition(revision: UInt64) throws -> EditOutcome {
        try edit(["op": "beginComposition", "expectedRevision": revision])
    }

    func updateComposition(id: UInt64, text: String, revision: UInt64) throws -> EditOutcome {
        try edit(["op": "updateComposition", "compositionId": id, "text": text, "expectedRevision": revision])
    }

    func commitComposition(id: UInt64, revision: UInt64) throws -> EditOutcome {
        try edit(["op": "commitComposition", "compositionId": id, "expectedRevision": revision])
    }

    func cancelComposition(id: UInt64, revision: UInt64) throws -> EditOutcome {
        try edit(["op": "cancelComposition", "compositionId": id, "expectedRevision": revision])
    }

    func execute(_ command: EditCommand, preferredX: Double?, revision: UInt64) throws
        -> (outcome: EditOutcome, preferredX: Double?, effect: DeleteEffect?)
    {
        struct Response: Decodable { var outcome: EditOutcome; var preferredX: Double?; var effect: DeleteEffect? }
        let response = try request([
            "op": "executeCommand", "command": command.json(preferredX: preferredX), "expectedRevision": revision,
        ]).decode(Response.self)
        return (response.outcome, response.preferredX, response.effect)
    }

    func undo(revision: UInt64) throws -> EditOutcome {
        try edit(["op": "undo", "expectedRevision": revision])
    }

    func redo(revision: UInt64) throws -> EditOutcome {
        try edit(["op": "redo", "expectedRevision": revision])
    }

    func copySelection(revision: UInt64) throws -> ClipboardContent {
        try request(["op": "copySelection", "expectedRevision": revision])
            .decode(ClipboardResponse.self).content
    }

    func cutSelection(revision: UInt64) throws -> (content: ClipboardContent, outcome: EditOutcome?) {
        let response = try request(["op": "cutSelection", "expectedRevision": revision])
            .decode(ClipboardResponse.self)
        return (response.content, response.outcome)
    }

    func pasteHtml(_ html: String, revision: UInt64) throws -> EditOutcome {
        try edit(["op": "pasteHtml", "html": html, "expectedRevision": revision])
    }

    func pasteFragment(_ id: UInt64, revision: UInt64) throws -> EditOutcome {
        try edit(["op": "pasteFragment", "fragment": id, "expectedRevision": revision])
    }

    private struct ClipboardResponse: Decodable {
        struct Payload: Decodable { var plainText: String; var html: String?; var fragment: UInt64? }
        var payload: Payload
        var outcome: EditOutcome?

        var content: ClipboardContent {
            ClipboardContent(plain: payload.plainText, html: payload.html, fragment: payload.fragment)
        }
    }

    // MARK: - 서식 (SsGi 패치: coreCommand / coreQuery)

    func applyCharFormat(_ change: CharFormatChange, block: CellBlock?, revision: UInt64) throws -> EditOutcome {
        try coreCommand(["command": "applyCharFormat", "props": change.rhwpProps], block: block, revision: revision)
    }

    func applyParaFormat(_ change: ParaFormatChange, block: CellBlock?, revision: UInt64) throws -> EditOutcome {
        try coreCommand(["command": "applyParaFormat", "props": change.rhwpProps], block: block, revision: revision)
    }

    private func coreCommand(_ command: [String: Any], block: CellBlock?, revision: UInt64) throws -> EditOutcome {
        var command = command
        if let block { command["block"] = try JSON.object(block) }
        return try edit(["op": "coreCommand", "command": command, "expectedRevision": revision])
    }

    func mergeLastEdits(revision: UInt64) throws -> EditOutcome {
        try edit(["op": "mergeLastEdits", "expectedRevision": revision])
    }

    // MARK: - 표 (SsGi 패치)

    func table(_ action: TableAction, block: CellBlock?, revision: UInt64) throws -> EditOutcome {
        try coreCommand(["command": "table", "action": action.json], block: block, revision: revision)
    }

    func tableInfo(at position: TextPosition) throws -> TableInfo {
        struct Response: Decodable { var result: TableInfo }
        return try request([
            "op": "coreQuery", "query": ["query": "tableInfo", "position": try JSON.object(position)],
        ]).decode(Response.self).result
    }

    func tableGeometry(at position: TextPosition, page: Int) throws -> [CellRect] {
        struct Response: Decodable { var result: [CellRect] }
        return try request([
            "op": "coreQuery",
            "query": ["query": "tableGeometry", "position": try JSON.object(position), "page": page],
        ]).decode(Response.self).result
    }

    func cellTexts(at position: TextPosition, block: CellBlock) throws -> [[CellText?]] {
        struct Response: Decodable { var result: [[CellText?]] }
        return try request([
            "op": "coreQuery",
            "query": ["query": "cellTexts", "position": try JSON.object(position), "block": try JSON.object(block)],
        ]).decode(Response.self).result
    }

    func formatState(at position: TextPosition) throws -> FormatState {
        let positionJSON = try JSON.object(position)
        let char = try request([
            "op": "coreQuery", "query": ["query": "charProperties", "position": positionJSON],
        ]).object["result"] as? [String: Any]
        let para = try request([
            "op": "coreQuery", "query": ["query": "paraProperties", "position": positionJSON],
        ]).object["result"] as? [String: Any]
        return FormatState(rhwpChar: char ?? [:], para: para ?? [:])
    }

    func inputText(revision: UInt64) throws -> InputText {
        struct Context: Decodable {
            var text: String
            var cursorScalar: Int
            var anchorScalar: Int?
            var absoluteStartScalar: UInt32
            var position: TextPosition
        }
        struct Response: Decodable { var context: Context }
        let context = try request(["op": "imeContext", "expectedRevision": revision]).decode(Response.self).context
        let scalars = context.text.unicodeScalars
        func utf16Offset(_ scalar: Int) -> Int {
            scalars.prefix(scalar).reduce(0) { $0 + UTF16.width($1) }
        }
        let cursor = utf16Offset(context.cursorScalar)
        let anchor = context.anchorScalar.map(utf16Offset) ?? cursor
        var start = context.position
        start.scalarOffset = context.absoluteStartScalar
        return InputText(
            text: context.text,
            selection: NSRange(location: min(cursor, anchor), length: abs(cursor - anchor)),
            start: start
        )
    }

    func searchAll(_ text: String, caseSensitive: Bool) throws -> [SearchMatch] {
        struct Response: Decodable { var result: [SearchMatch] }
        return try request([
            "op": "coreQuery",
            "query": ["query": "searchAll", "text": text, "caseSensitive": caseSensitive],
        ]).decode(Response.self).result
    }

    func replaceAll(_ text: String, with replacement: String, caseSensitive: Bool, revision: UInt64) throws
        -> EditOutcome
    {
        try edit([
            "op": "coreCommand",
            "command": [
                "command": "replaceAll", "query": text, "replacement": replacement,
                "caseSensitive": caseSensitive,
            ],
            "expectedRevision": revision,
        ])
    }

    func pageMetrics(_ index: Int) throws -> PageMetrics {
        struct Response: Decodable { var result: PageMetrics }
        return try request(["op": "coreQuery", "query": ["query": "pageInfo", "page": index]])
            .decode(Response.self).result
    }

    func setScreenMarks(_ marks: ScreenMarks) throws {
        _ = try request([
            "op": "setViewOptions",
            "options": [
                "controlCodes": marks.controlCodes,
                "paragraphMarks": marks.paragraphMarks,
                "transparentBorders": marks.transparentBorders,
            ],
        ])
    }

    func layoutCodeSummary() throws -> [LayoutCodeCount] {
        struct Response: Decodable { var result: [LayoutCodeCount] }
        return try request(["op": "coreQuery", "query": ["query": "controlSummary"]])
            .decode(Response.self).result
    }

    func deleteLayoutCodes(_ kinds: [String], revision: UInt64) throws -> EditOutcome {
        try edit([
            "op": "coreCommand",
            "command": ["command": "deleteControls", "kinds": kinds],
            "expectedRevision": revision,
        ])
    }

    // MARK: - 저장

    func prepareSave(as format: DocumentFormat) throws -> PreparedSave {
        let result = try request(["op": "prepareSave", "format": format.rawValue]).object
        let buffer = try result.uint64("buffer")
        defer { RhwpFFI.releaseBuffer(buffer) }
        let data = try RhwpFFI.copyBuffer(buffer, byteLength: try result.int("byteLength"))

        guard let token = result["token"] else { throw RhwpError.invalidResponse }
        let tokenJSON = try JSONSerialization.data(withJSONObject: token, options: .fragmentsAllowed)
        return PreparedSave(
            data: data,
            token: String(decoding: tokenJSON, as: UTF8.self),
            format: format,
            contentLossWarnings: Self.warnings(from: result["report"])
        )
    }

    func acknowledgeSave(_ save: PreparedSave) throws {
        _ = try request(["op": "acknowledgeSave", "token": try Self.decodeToken(save.token)])
    }

    func cancelSave(_ save: PreparedSave) throws {
        _ = try request(["op": "cancelSave", "token": try Self.decodeToken(save.token)])
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        _ = try? RhwpFFI.call { rhwp_session_close(handle) }
    }

    // MARK: - Private

    private func request(_ body: [String: Any]) throws -> RhwpResponse {
        let json = try JSONSerialization.data(withJSONObject: body)
        return try json.withUnsafeBytes { bytes in
            try RhwpFFI.call {
                rhwp_session_request(handle, bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count)
            }
        }
    }

    private func edit(_ body: [String: Any]) throws -> EditOutcome {
        struct Response: Decodable { var outcome: EditOutcome }
        return try request(body).decode(Response.self).outcome
    }

    private static func decodeToken(_ token: String) throws -> Any {
        try JSONSerialization.jsonObject(with: Data(token.utf8), options: .fragmentsAllowed)
    }

    /// ContentLossReport: `{"count":0,"losses":[...],"outputFormat":"hwpx","schemaVersion":1}`.
    /// 손실 항목의 세부 구조는 아직 확인하지 못해서, `losses` 안의 문자열을 모아서 보여준다.
    private static func warnings(from report: Any?) -> [String] {
        guard let losses = (report as? [String: Any])?["losses"] as? [Any] else { return [] }
        var messages: [String] = []
        func collect(_ value: Any) {
            switch value {
            case let text as String: messages.append(text)
            case let list as [Any]: list.forEach(collect)
            case let object as [String: Any]: object.values.forEach(collect)
            default: break
            }
        }
        losses.forEach(collect)
        return messages
    }
}

nonisolated enum RhwpError: LocalizedError {
    case nullResponse
    case invalidResponse
    case failed(code: String, message: String)

    var errorDescription: String? {
        switch self {
        case .nullResponse, .invalidResponse:
            "rhwp 엔진이 알 수 없는 응답을 돌려줬어요."
        case let .failed(code, message):
            "rhwp 엔진 오류 (\(code)): \(message)"
        }
    }

    /// 엔진이 아직 못 하는 편집을 사용자에게 알려 줄 짧은 문장. 알 수 없는 오류면 nil.
    var userNotice: String? {
        guard case let .failed(_, message) = self else { return nil }
        let notices: [(String, String)] = [
            ("text-box", "그림·글상자는 아직 고칠 수 없어요"),
            ("only table-cell paths", "글상자·머리말 안은 아직 고칠 수 없어요"),
            ("number inside a field", "누름틀 안의 자동 번호는 아직 지울 수 없어요"),
            ("one table cell", "표 안과 밖에 걸쳐서는 고를 수 없어요"),
            ("nested table cells", "표 안의 표에서는 아직 모양을 바꿀 수 없어요"),
            ("inside nested tables", "표 안의 표에서는 아직 줄·칸을 바꿀 수 없어요"),
            ("table inside a table cell", "셀 안에는 아직 표를 넣을 수 없어요"),
            ("not inside a table", "먼저 표 안을 누르세요"),
            ("two or more cells", "합칠 셀을 두 개 넘게 끌어서 고르세요"),
            ("too many table cells", "셀이 너무 많아요 (10,000개까지)"),
            ("different borders per row", "줄마다 칸 경계가 다른 표는 칸 너비를 끌어서 바꿀 수 없어요"),
            ("made only of merged cells", "합친 셀만 있는 줄은 높이를 바꿀 수 없어요"),
            ("원본 테두리를 보존", "이 표는 테두리가 복잡해서 아직 셀을 합치거나 나눌 수 없어요"),
            ("칸 경계가 달라", "줄마다 칸 경계가 달라서 너비를 같게 할 수 없어요"),
            ("경계가 줄마다 달라", "합친 셀의 경계가 서로 어긋나서 크기를 같게 할 수 없어요"),
            ("행 높이를 재지 못해", "이 표는 줄 높이를 잴 수 없어서 같게 할 수 없어요"),
            ("no borders to change", "안쪽 선은 셀을 두 개 넘게 골라야 바꿀 수 있어요"),
            ("테두리 조각", "이 표의 테두리는 아직 바꿀 수 없어요"),
            ("between 1 and 100", "한 번에 100줄·100칸까지 추가할 수 있어요"),
            ("손상된", "표 구조가 어긋나 있어서 이 명령을 쓸 수 없어요"),
            ("결과 셀에 개체나 다른 필드", "그림이나 누름틀이 든 셀에는 계산식을 넣을 수 없어요"),
            ("계산식 오류", "계산할 숫자가 없거나 계산식이 서로 물려 있어요"),
            ("clipboard paragraph limit", "내용이 너무 길어요. 한 번에 10,000줄까지 붙일 수 있어요"),
            ("clipboard payload is too large", "내용이 너무 길어서 한 번에 복사하거나 붙일 수 없어요"),
            ("cross-section", "여러 구역에 걸쳐서는 고칠 수 없어요"),
        ]
        return notices.first { message.contains($0.0) }?.1
    }
}

/// `ok:true` 인 엔진 응답.
private nonisolated struct RhwpResponse {
    let data: Data
    let object: [String: Any]

    func decode<T: Decodable>(_ type: T.Type) throws -> T {
        try JSONDecoder().decode(type, from: data)
    }
}

private nonisolated enum JSON {
    static func object<T: Encodable>(_ value: T) throws -> Any {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
    }
}

private nonisolated enum RhwpFFI {
    /// C 함수가 돌려준 JSON 문자열을 파싱하고 해제한다. `ok`가 false면 오류로 던진다.
    static func call(_ body: () -> UnsafeMutablePointer<CChar>?) throws -> RhwpResponse {
        guard let pointer = body() else { throw RhwpError.nullResponse }
        defer { rhwp_string_free(pointer) }

        let data = Data(bytes: pointer, count: strlen(pointer))
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let ok = object["ok"] as? Bool
        else {
            throw RhwpError.invalidResponse
        }
        guard ok else {
            throw RhwpError.failed(
                code: object["code"] as? String ?? "unknown",
                message: object["error"] as? String ?? "요청이 실패했어요."
            )
        }
        return RhwpResponse(data: data, object: object)
    }

    static func copyBuffer(_ buffer: UInt64, byteLength: Int) throws -> Data {
        guard byteLength > 0 else { return Data() }
        var data = Data(count: byteLength)
        _ = try data.withUnsafeMutableBytes { destination in
            try call {
                rhwp_session_buffer_copy(buffer, destination.bindMemory(to: UInt8.self).baseAddress, byteLength)
            }
        }
        return data
    }

    static func releaseBuffer(_ buffer: UInt64) {
        _ = try? call { rhwp_session_buffer_release(buffer) }
    }
}

// MARK: - 서식 값 ↔ rhwp JSON
// 글자 크기는 1/100 pt (10pt = 1000), 색은 "#rrggbb", 줄 간격은 % 이다.

private nonisolated extension CharFormatChange {
    var rhwpProps: [String: Any] {
        var props: [String: Any] = [:]
        if let bold { props["bold"] = bold }
        if let italic { props["italic"] = italic }
        if let underline {
            props["underline"] = underline
            props["underlineType"] = underline ? "Bottom" : "None"
        }
        if let strikethrough { props["strikethrough"] = strikethrough }
        if let isSuperscript { props["superscript"] = isSuperscript }
        if let isSubscript { props["subscript"] = isSubscript }
        if let fontName { props["fontName"] = fontName }
        if let fontSize { props["fontSize"] = Int((fontSize * 100).rounded()) }
        if let textColor { props["textColor"] = textColor.lowercased() }
        // 형광펜 없음 = 흰 음영 (rhwp 기본값)
        if let shadeColor { props["shadeColor"] = shadeColor == "none" ? "#ffffff" : shadeColor.lowercased() }
        return props
    }
}

private nonisolated extension ParaFormatChange {
    var rhwpProps: [String: Any] {
        var props: [String: Any] = [:]
        if let alignment { props["alignment"] = alignment.rawValue }
        if let lineSpacingPercent {
            props["lineSpacing"] = lineSpacingPercent
            props["lineSpacingType"] = "Percent"
        }
        return props
    }
}

private nonisolated extension FormatState {
    init(rhwpChar char: [String: Any], para: [String: Any]) {
        self.init()
        bold = char["bold"] as? Bool ?? false
        italic = char["italic"] as? Bool ?? false
        underline = char["underline"] as? Bool ?? false
        strikethrough = char["strikethrough"] as? Bool ?? false
        isSuperscript = char["superscript"] as? Bool ?? false
        isSubscript = char["subscript"] as? Bool ?? false
        fontName = char["fontFamily"] as? String
        fontSize = (char["fontSize"] as? NSNumber).map { $0.doubleValue / 100 }
        textColor = char["textColor"] as? String
        if let shade = (char["shadeColor"] as? String)?.lowercased(), shade != "#ffffff" {
            shadeColor = shade
        }
        alignment = (para["alignment"] as? String).flatMap(ParagraphAlignment.init(rawValue:))
        if (para["lineSpacingType"] as? String) == "Percent" {
            lineSpacingPercent = (para["lineSpacing"] as? NSNumber).map { Int($0.doubleValue.rounded()) }
        }
    }
}

private nonisolated extension Dictionary where Key == String, Value == Any {
    func int(_ key: String) throws -> Int {
        guard let value = (self[key] as? NSNumber)?.intValue else { throw RhwpError.invalidResponse }
        return value
    }

    func uint64(_ key: String) throws -> UInt64 {
        guard let value = (self[key] as? NSNumber)?.uint64Value else { throw RhwpError.invalidResponse }
        return value
    }
}
#endif
