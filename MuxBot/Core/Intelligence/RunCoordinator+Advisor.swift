import Foundation

/// One question to darkmux with everything it needs in the message: no
/// project, no files and no tools (darkmux's `advisor` role, darkmux #4051).
extension RunCoordinator {
    private static let advisorRole = "advisor"
    private static let advisorLimit: TimeInterval = 300

    enum AdvisorError: LocalizedError {
        case notPaired, needsNewerDarkmux, model(String), stopped, noAnswer
        var errorDescription: String? {
            switch self {
            case .notPaired: String(localized: "Mux Bot isn’t paired with darkmux on this Mac.")
            case .needsNewerDarkmux: String(localized: "darkmux on this Mac needs an update first.")
            case let .model(why): why
            case .stopped: String(localized: "The run was stopped in darkmux.")
            case .noAnswer: String(localized: "The model didn’t give an answer.")
            }
        }
    }

    func advise(_ message: String) async throws -> String {
        if let advisorSource { return try await advisorSource(message) }
        guard let connection, let token = connection.token else { throw AdvisorError.notPaired }
        let client = connection.client
        let listed: [DarkmuxClient.ProfileInfo]
        do {
            listed = try await client.profiles(token: token, role: Self.advisorRole).profiles
        } catch let error as DarkmuxClient.ClientError where error.status == 400 {
            throw AdvisorError.needsNewerDarkmux
        }
        let settings = currentModelSettings()
        let choice = ModelChoice.resolve(mode: settings.mode(forBot: nil), order: settings.order, listed: listed, previous: nil, rerunAfterNotMet: false)
        if let why = choice.unavailable { throw AdvisorError.model(why) }
        let id = try await submitWhenFree(message, profile: choice.profile, client: client, token: token)
        do {
            return try await answer(of: id, client: client, token: token)
        } catch {
            // Nobody waits for it any more.
            if error is CancellationError || (error as? URLError)?.code == .timedOut { Task { try? await client.cancelWork(token: token, workId: id) } }
            throw error
        }
    }

    /// darkmux runs two of this app's runs at once; a third waits a while.
    private func submitWhenFree(_ message: String, profile: String?, client: DarkmuxClient, token: String) async throws -> String {
        let end = Date.now.addingTimeInterval(60)
        while true {
            do {
                return try await client.submitWork(token: token, role: Self.advisorRole, message: message, profile: profile, workspace: nil).workId
            } catch let error as DarkmuxClient.ClientError where error.status == 429 && Date.now < end {
                try await Task.sleep(for: .seconds(4))
            }
        }
    }

    private func answer(of id: String, client: DarkmuxClient, token: String) async throws -> String {
        let end = Date.now.addingTimeInterval(Self.advisorLimit)
        var misses = 0
        while Date.now < end {
            try await Task.sleep(for: .seconds(1))
            let status: DarkmuxClient.WorkStatus
            do {
                status = try await client.workStatus(token: token, workId: id)
                misses = 0
            } catch let error as URLError {
                misses += 1
                if misses > 5 { throw error }
                continue
            }
            switch status.status {
            case "running", "cancelling": continue
            case "done":
                let answer = (status.finalAssistant ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !answer.isEmpty else { throw AdvisorError.noAnswer }
                return answer
            case "cancelled": throw AdvisorError.stopped
            default: throw AdvisorError.model(RunResultText.failure(code: status.code, error: status.error ?? "", reason: status.reason))
            }
        }
        throw URLError(.timedOut)
    }
}
