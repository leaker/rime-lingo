// The process that holds a translation model, started and ended by the input method:
// several gigabytes and whatever can go wrong with them stay out of the process people
// type with, and ending it gives all of the memory back.
//
//     rimelingo-translate <model directory> <text before a request> <text after it>
//
// See TranslationHelperMessages.swift for what goes over standard input and output.
import Foundation
import HyMT3
import RimeLingoCore
import Synchronization

guard CommandLine.arguments.count == 4 else {
    FileHandle.standardError.write(Data("usage: rimelingo-translate <model directory> <head> <tail>\n".utf8))
    exit(64)
}

/// Ends the process at once, whatever the GPU is doing. The system takes everything back.
@Sendable func end(_ status: Int32) -> Never { _exit(status) }

@Sendable func answer(_ reply: TranslationHelperReply) {
    guard let line = try? TranslationHelperLines.encode(reply) else { return }
    // Nobody is listening any more: there is nothing left to do.
    do { try FileHandle.standardOutput.write(contentsOf: line) } catch { end(0) }
}

/// The requests waiting, and the ones given up by the input method.
struct Requests {
    var waiting: [(id: UInt64, prompt: String)] = []
    var cancelled: Set<UInt64> = []
}

let requests = Mutex(Requests())
let arrived = DispatchSemaphore(value: 0)

signal(SIGPIPE, SIG_IGN)
Thread.detachNewThread {
    var lines = TranslationHelperLines()
    while true {
        let data = FileHandle.standardInput.availableData
        // The input method closed the pipe, or is gone.
        if data.isEmpty { end(0) }
        for command in lines.append(data, as: TranslationHelperCommand.self) {
            if let prompt = command.prompt {
                requests.withLock { $0.waiting.append((command.id, prompt)) }
                arrived.signal()
            } else {
                requests.withLock { _ = $0.cancelled.insert(command.id) }
            }
        }
    }
}

// The model stays on this thread.
let model: TranslationModel
do {
    model = try TranslationModel(
        directory: URL(fileURLWithPath: CommandLine.arguments[1]), head: CommandLine.arguments[2], tail: CommandLine.arguments[3])
} catch {
    answer(.init(id: 0, failure: .modelNotLoaded))
    end(1)
}
model.stayResident(true)
model.warmUp()
answer(.ready)

// The model stays at hand for as long as this process lives, unless other applications need
// the memory: then it comes back with the next request, so that the two do not take it from
// each other in turns.
let shortage = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .global())
shortage.setEventHandler { arrived.signal() }
shortage.activate()

while true {
    arrived.wait()
    // Woken without a request: memory is short.
    guard let (id, prompt) = requests.withLock({ $0.waiting.isEmpty ? nil : $0.waiting.removeFirst() }) else {
        model.stayResident(false)
        continue
    }
    model.stayResident(true)
    let result = autoreleasepool { model.reply(to: prompt) { requests.withLock { $0.cancelled.contains(id) } } }
    switch result {
    case let .success(text): answer(.init(id: id, text: text))
    case .failure(.promptTooLong): answer(.init(id: id, failure: .promptTooLong))
    case .failure(.failed): answer(.init(id: id, failure: .failed))
    case .failure(.cancelled): answer(.init(id: id, failure: .cancelled))
    }
    requests.withLock { $0.cancelled = $0.cancelled.filter { $0 > id } }
}
