import AppKit

/// 이 앱에서 복사했다는 표시. 내용은 엔진이 들고 있고 클립보드에는 그 번호만 적는다.
/// 앱을 껐다 켜면 엔진의 복사본이 사라지므로 어느 실행에서 복사했는지도 함께 적는다.
struct CopiedFragment {
    private static let type = NSPasteboard.PasteboardType("com.lantern111.ssgi.fragment")
    private static let run = UUID().uuidString

    var id: UInt64

    init(id: UInt64) {
        self.id = id
    }

    init?(_ pasteboard: NSPasteboard) {
        guard let parts = pasteboard.string(forType: Self.type)?.split(separator: " "),
              parts.count == 2, parts[0] == Self.run, let id = UInt64(parts[1])
        else { return nil }
        self.id = id
    }

    func write(to pasteboard: NSPasteboard) {
        pasteboard.setString("\(Self.run) \(id)", forType: Self.type)
    }
}
