import Foundation

/// Loads the shape of the current print when it can, and says why when it can't.
@MainActor
final class PrintShapeLoader: ObservableObject {
    enum State { case none, loading, ready(PrintShape), unavailable(String) }
    @Published private(set) var state: State = .none
    private var job: PrintFile.Job?
    private var task: Task<Void, Never>?

    var shape: PrintShape? { if case .ready(let s) = state { return s }; return nil }

    func load(_ new: PrintFile.Job?, locate: @escaping () async throws -> LocalTarget) {
        if let new, new == job, !isUnavailable { return }
        task?.cancel()
        job = new
        guard let new else { state = .none; return }
        state = .loading
        task = Task { [weak self] in
            for attempt in 1... {
                do {
                    var complete = new
                    if new.host.isEmpty {
                        let t = try await locate()
                        guard t.serial == new.serial else { return }     // another printer was picked meanwhile
                        complete.host = t.host; complete.accessCode = t.accessCode
                    }
                    let shape = try await Self.fetch(complete)
                    guard !Task.isCancelled else { return }
                    Log.app.info("Print shape loaded")
                    self?.state = .ready(shape)
                    return
                } catch {
                    guard !Task.isCancelled else { return }
                    Log.app.info("Print shape unavailable: \(error.localizedDescription, privacy: .public)")
                    self?.state = .unavailable(error.localizedDescription)
                    // The printer's storage is easily too busy to answer; a file that isn't there won't turn up.
                    if attempt == 3 || Self.isFinal(error) { return }
                    try? await Task.sleep(nanoseconds: 30_000_000_000)
                    guard !Task.isCancelled else { return }
                    self?.state = .loading
                }
            }
        }
    }

    private static func isFinal(_ e: Error) -> Bool {
        switch e as? PrintFileError { case .notOnPrinter, .unreadable: true; default: false }
    }

    private var isUnavailable: Bool { if case .unavailable = state { return true }; return false }

    /// Runs off the main thread: downloads, parses and builds the outlines.
    private nonisolated static func fetch(_ job: PrintFile.Job) async throws -> PrintShape {
        let model = try await PrintFile.load(job)
        guard let shape = PrintShape(model) else { throw PrintFileError.unreadable }
        return shape
    }
}
