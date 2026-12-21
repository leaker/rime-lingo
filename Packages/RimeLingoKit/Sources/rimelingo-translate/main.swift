// The process that holds a translation model, started and ended by the input method:
// several gigabytes and whatever can go wrong with them stay out of the process people
// type with, and ending it gives all of the memory back.
//
//     rimelingo-translate <model.gguf> <text before a request> <text after it>
//
// See TranslationHelperMessages.swift for what goes over standard input and output.
import Foundation
import RimeLingoCore
import Synchronization

guard CommandLine.arguments.count == 4 else {
    FileHandle.standardError.write(Data("usage: rimelingo-translate <model.gguf> <head> <tail>\n".utf8))
    exit(64)
}

/// Ends the process without running the C++ destructors: llama.cpp aborts there while a model
/// is still loaded, which would leave a crash report. The system takes everything back.
@Sendable func end(_ status: Int32) -> Never { _exit(status) }

/// The requests given up by the input method. Written by the reader, read by the worker.
let cancelled = Mutex<Set<UInt64>>([])
let worker = DispatchQueue(label: "translate", qos: .userInitiated)

@Sendable func answer(_ reply: TranslationHelperReply) {
    guard let line = try? TranslationHelperLines.encode(reply) else { return }
    // Nobody is listening any more: there is nothing left to do.
    do { try FileHandle.standardOutput.write(contentsOf: line) } catch { end(0) }
}

signal(SIGPIPE, SIG_IGN)
nonisolated(unsafe) var model: TranslationModel?
worker.async {
    model = TranslationModel(path: CommandLine.arguments[1], head: CommandLine.arguments[2], tail: CommandLine.arguments[3])
    guard let model else {
        answer(.init(id: 0, failure: .modelNotLoaded))
        end(1)
    }
    model.warmUp()
    answer(.ready)
}

var lines = TranslationHelperLines()
while true {
    let data = FileHandle.standardInput.availableData
    // The input method closed the pipe, or is gone.
    if data.isEmpty { end(0) }
    for command in lines.append(data, as: TranslationHelperCommand.self) {
        guard let prompt = command.prompt else {
            cancelled.withLock { _ = $0.insert(command.id) }
            continue
        }
        worker.async {
            let result = model?.reply(to: prompt) { cancelled.withLock { $0.contains(command.id) } }
            switch result {
            case let .success(text)?: answer(.init(id: command.id, text: text))
            case let .failure(error)?: answer(.init(id: command.id, failure: error.failure))
            case nil: answer(.init(id: command.id, failure: .failed))
            }
            cancelled.withLock { $0 = $0.filter { $0 > command.id } }
        }
    }
}
