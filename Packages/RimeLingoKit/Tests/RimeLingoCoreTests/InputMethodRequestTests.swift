import Foundation
import RimeLingoCore
import Testing

@MainActor
struct InputMethodRequestTests {
    /// Answers like the input method does, on a private center.
    private func center(ok: Bool, message: String? = nil) -> NotificationCenter {
        let center = NotificationCenter()
        _ = center.addObserver(forName: InputMethodRequest.reload, object: nil, queue: nil) { [weak center] note in
            let request = note.userInfo?["request"] as? String ?? ""
            var info: [String: Any] = ["request": request, "ok": ok]
            if let message { info["message"] = message }
            center?.post(name: InputMethodRequest.progress, object: nil, userInfo: ["request": request])
            center?.post(name: InputMethodRequest.result, object: nil, userInfo: info)
        }
        return center
    }

    @Test func theAnswerDecidesTheOutcome() throws {
        try InputMethodRequest(center: center(ok: true), isRunning: { true }).perform(mode: "sync")
        let refused = InputMethodRequest(center: center(ok: false, message: "busy"), isRunning: { true })
        let failure = #expect(throws: InputMethodRequest.Failure.self) { try refused.perform(mode: "sync") }
        #expect(failure?.description == "busy")
    }

    @Test func silenceAndQuittingAreFailures() {
        let silent = InputMethodRequest(center: NotificationCenter(), acknowledgeWithin: 0.1, isRunning: { true })
        #expect(throws: InputMethodRequest.Failure.self) { try silent.perform(mode: "sync") }
        let gone = InputMethodRequest(center: NotificationCenter(), isRunning: { false })
        #expect(throws: InputMethodRequest.Failure.self) { try gone.perform(mode: "sync") }
    }
}
