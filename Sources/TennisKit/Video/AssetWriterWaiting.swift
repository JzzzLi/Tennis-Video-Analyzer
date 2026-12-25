import AVFoundation

extension AVAssetWriter {
    /// Why writing failed, in words that help.
    var problem: String? {
        if error?.isInterruption == true { return "It was interrupted. Keep the app open until the video is written." }
        guard let error = error as NSError? else { return nil }
        // "The operation could not be completed" alone tells nobody anything: the numbers can be looked up.
        let codes = [error, error.userInfo[NSUnderlyingErrorKey] as? NSError].compactMap { $0.map { "\($0.code)" } }
        return "\(error.localizedDescription) (\(codes.joined(separator: ", ")))"
    }

    /// Returns once `input` takes more data. Throws if the task was cancelled, or if writing failed or
    /// hasn't moved for about half a minute.
    /// - Parameter feed: hands other data to the writer (it keeps picture and sound together, so it may be
    ///   waiting for the other one); returns whether it did.
    func waitUntilReady(_ input: AVAssetWriterInput, feed: () -> Bool = { false }) async throws {
        var idle = 0
        while !input.isReadyForMoreMediaData {
            if Task.isCancelled { cancelWriting(); throw TennisKitError.cancelled }
            guard status == .writing, idle < 15_000 else {
                throw TennisKitError.cannotWrite(problem ?? "the system's video encoder stopped responding")
            }
            if feed() { idle = 0; continue }
            idle += 1
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
    }
}

extension Error {
    /// The system stopped the work because the app left the screen (iPhone and iPad only).
    var isInterruption: Bool {
        #if os(iOS)
        return (self as? AVError)?.code == .operationInterrupted
        #else
        return false
        #endif
    }
}
