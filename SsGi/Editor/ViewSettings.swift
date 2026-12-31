import Foundation

/// 쪽 모양: 쪽을 한 줄에 몇 개씩 놓을지.
enum PageArrangement: Int, CaseIterable, Identifiable {
    case one = 1
    case two = 2
    case three = 3

    var id: Int { rawValue }
    var columns: Int { rawValue }

    var label: String {
        switch self {
        case .one: "한 쪽"
        case .two: "두 쪽"
        case .three: "세 쪽"
        }
    }

    var symbol: String {
        switch self {
        case .one: "rectangle.portrait"
        case .two: "rectangle.split.2x1"
        case .three: "rectangle.split.3x1"
        }
    }
}

/// 배율을 정하는 방식. 맞춤이면 창 크기가 바뀔 때마다 배율을 다시 잡는다.
enum ZoomMode: Equatable {
    case custom
    case fitWidth
    case fitPage
}

/// 보기 설정은 한 번 정하면 다음에 여는 문서에도 이어진다 (쪽 모양·배율은 창마다 따로).
enum ViewDefaults {
    private static let marksKey = "view.screenMarks"
    private static let rulerKey = "view.ruler"
    private static let gridKey = "view.grid"
    private static let tableToolbarKey = "view.tableToolbar"

    static var marks: ScreenMarks {
        get {
            UserDefaults.standard.data(forKey: marksKey)
                .flatMap { try? JSONDecoder().decode(ScreenMarks.self, from: $0) } ?? ScreenMarks()
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: marksKey) }
    }

    static var ruler: Bool {
        get { UserDefaults.standard.bool(forKey: rulerKey) }
        set { UserDefaults.standard.set(newValue, forKey: rulerKey) }
    }

    static var grid: Bool {
        get { UserDefaults.standard.bool(forKey: gridKey) }
        set { UserDefaults.standard.set(newValue, forKey: gridKey) }
    }

    /// 처음에는 켜져 있다.
    static var tableToolbar: Bool {
        get { UserDefaults.standard.object(forKey: tableToolbarKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: tableToolbarKey) }
    }
}
