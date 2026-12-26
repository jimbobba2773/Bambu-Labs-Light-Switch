import Foundation

/// Loads the shape of the current print when it can, and says why when it can't.
@MainActor
final class PrintShapeLoader: ObservableObject {
    enum State { case none, loading, ready(PrintShape), unavailable(String) }
    @Published private(set) var state: State = .none
    private var job: PrintFile.Job?
    private var task: Task<Void, Never>?

    var shape: PrintShape? { if case .ready(let s) = state { return s }; return nil }

    func load(_ new: PrintFile.Job?) {
        if let new, new == job, !isUnavailable { return }
        task?.cancel()
        job = new
        guard let new else { state = .none; return }
        state = .loading
        task = Task { [weak self] in
            do {
                let shape = try await Self.fetch(new)
                guard !Task.isCancelled else { return }
                self?.state = .ready(shape)
            } catch {
                guard !Task.isCancelled else { return }
                Log.app.info("Print shape unavailable: \(error.localizedDescription, privacy: .public)")
                self?.state = .unavailable(error.localizedDescription)
            }
        }
    }

    private var isUnavailable: Bool { if case .unavailable = state { return true }; return false }

    /// Runs off the main thread: downloads, parses and builds the outlines.
    private nonisolated static func fetch(_ job: PrintFile.Job) async throws -> PrintShape {
        let model = try await PrintFile.load(job)
        guard let shape = PrintShape(model) else { throw PrintFileError.message("The print file couldn’t be read.") }
        return shape
    }
}
