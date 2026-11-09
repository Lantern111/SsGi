import Foundation

/// 문서 엔진 전용 스레드.
///
/// rhwp 세션 핸들은 만든 OS 스레드에서만 쓸 수 있다. 그래서 모든 엔진 호출을 이 스레드 하나에서
/// 들어온 순서대로 처리한다. 메인 스레드는 결과를 기다리는 동안 막히지 않는다.
nonisolated final class EngineThread: @unchecked Sendable {
    static let shared = EngineThread()

    private let condition = NSCondition()
    private var jobs: [() -> Void] = []
    private let thread: Thread

    private init() {
        let box = JobQueueBox()
        thread = Thread { box.queue?.runLoop() }
        thread.name = "SsGi.Engine"
        thread.qualityOfService = .userInitiated
        // 레이아웃·렌더링 재귀가 깊어서 기본 스택(512KB)보다 넉넉하게 잡는다.
        thread.stackSize = 16 << 20
        box.queue = self
        thread.start()
    }

    var isCurrent: Bool { Thread.current === thread }

    private func runLoop() {
        while true {
            condition.lock()
            while jobs.isEmpty { condition.wait() }
            let job = jobs.removeFirst()
            condition.unlock()
            autoreleasepool { job() }
        }
    }

    /// 결과를 기다리지 않고 맡긴다.
    func enqueue(_ job: @escaping () -> Void) {
        condition.lock()
        jobs.append(job)
        condition.signal()
        condition.unlock()
    }

    /// 엔진 스레드에서 실행하고 결과를 비동기로 받는다.
    func run<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            enqueue {
                continuation.resume(with: Result { try work() })
            }
        }
    }

    /// 엔진 스레드에서 실행하고 끝날 때까지 기다린다. 저장처럼 동기로 답해야 하는 곳에서만 쓴다.
    /// 앞서 맡긴 작업이 모두 끝난 뒤에 실행된다.
    func sync<T>(_ work: @escaping () throws -> T) throws -> T {
        if isCurrent { return try work() }
        let box = ResultBox<T>()
        let done = DispatchSemaphore(value: 0)
        enqueue {
            box.result = Result { try work() }
            done.signal()
        }
        done.wait()
        return try box.result!.get()
    }
}

private nonisolated final class JobQueueBox: @unchecked Sendable {
    weak var queue: EngineThread?
}

private nonisolated final class ResultBox<T>: @unchecked Sendable {
    var result: Result<T, Error>?
}
