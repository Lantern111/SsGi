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

/// 목록을 만들 때 쓸 모양. 마지막에 고른 것이 다음 문서에도 이어진다.
enum ListDefaults {
    private static let bulletKey = "list.bullet"
    private static let numbersKey = "list.numbers"
    private static let automaticKey = "list.automatic"

    static var bullet: String {
        get { UserDefaults.standard.string(forKey: bulletKey).flatMap { $0.count == 1 ? $0 : nil } ?? BulletChoice.all[0] }
        set { UserDefaults.standard.set(newValue, forKey: bulletKey) }
    }

    static var numbers: NumberPreset {
        get {
            let name = UserDefaults.standard.string(forKey: numbersKey)
            return NumberPreset.all.first { $0.name == name } ?? .standard
        }
        set { UserDefaults.standard.set(newValue.name, forKey: numbersKey) }
    }

    /// 문단 첫머리에 "1. " 이나 "- " 를 치면 저절로 목록으로 바꾼다. 처음에는 켜져 있다.
    static var isAutomatic: Bool {
        get { UserDefaults.standard.object(forKey: automaticKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: automaticKey) }
    }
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
