import Foundation

/// 입력기에 알려 주는 커서 둘레의 글. 한자 변환이나 길게 눌러 악센트 고르기처럼, 이미 넣은 글자를 읽고 바꾸는
/// 기능이 이것을 쓴다. 좌표는 UTF-16 이고 `text` 의 처음이 0이다.
nonisolated struct InputText: Sendable, Equatable {
    var text = ""
    var selection = NSRange(location: 0, length: 0)
    /// `text` 의 첫 글자가 있는 자리. 커서가 없으면 nil.
    var start: TextPosition?

    /// 엔진이 아직 처리하지 않은 입력을 미리 반영한다.
    mutating func replace(_ range: NSRange, with string: String) {
        let string = string as NSString
        guard let range = range.clamped(to: text) else { return }
        text = (text as NSString).replacingCharacters(in: range, with: string as String)
        selection = NSRange(location: range.location + string.length, length: 0)
    }

    func substring(_ range: NSRange) -> (text: String, range: NSRange)? {
        guard let range = range.clamped(to: text), range.length > 0 else { return nil }
        return ((text as NSString).substring(with: range), range)
    }

    /// 문서에서 `range` 에 해당하는 선택 영역.
    func documentSelection(_ range: NSRange) -> TextSelection? {
        guard var anchor = start, let range = range.clamped(to: text) else { return nil }
        let whole = text as NSString
        let before = whole.substring(to: range.location).unicodeScalars.count
        let length = whole.substring(with: range).unicodeScalars.count
        anchor.scalarOffset += UInt32(before)
        var focus = anchor
        focus.scalarOffset += UInt32(length)
        return TextSelection(anchor: anchor, focus: focus)
    }
}

private nonisolated extension NSRange {
    /// 글 안으로 자른 범위. 시작이 글 밖이면 nil.
    func clamped(to text: String) -> NSRange? {
        let length = (text as NSString).length
        guard location != NSNotFound, location >= 0, location <= length else { return nil }
        return NSRange(location: location, length: min(self.length, length - location))
    }
}
