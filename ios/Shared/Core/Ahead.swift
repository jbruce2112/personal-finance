import Foundation

// Loading the other pages before they're asked for, so they open at once, and away from home too.

/// Runs after a screen has loaded from the server, one batch at a time, and keeps what comes back.
@MainActor
final class Ahead {
    enum Job: Hashable {
        /// Every tab, range and open account.
        case everything
        /// One account's time ranges.
        case ranges(Int)
    }
    /// The loading that's under way, if any.
    private(set) var task: Task<Void, Never>?
    /// Jobs done, running or waiting since there was last a reason to load again.
    private var taken: Set<Job> = []
    private var waiting: [(job: Job, shown: String)] = []
    private var failed: [Job] = []
    /// The server can't answer for many pages at once.
    private var isOld = false

    /// There's a new reason to load, or the sign-in changed.
    func reset() {
        task?.cancel()
        task = nil
        taken = []; waiting = []; failed = []; isOld = false
    }

    /// A screen's page, `path`, has just arrived from the server.
    func loaded(_ path: String, _ session: Session) {
        guard !isOld else { return }
        for job in [.everything] + (Self.account(in: path).map { [.ranges($0)] } ?? []) + failed where !taken.contains(job) {
            taken.insert(job)
            waiting.append((job, path))
        }
        failed = []
        if task == nil, !waiting.isEmpty { task = Task { await run(session) } }
    }

    private func run(_ session: Session) async {
        while !Task.isCancelled, !waiting.isEmpty {
            let (job, shown) = waiting.removeFirst()
            do {
                try await fetch(job, leaving: shown, session)
            } catch {
                guard !Task.isCancelled else { return }
                // What couldn't be fetched is due again after the next screen that loads.
                let due = error is Missed ? [job] : [job] + waiting.map(\.job)
                taken.subtract(due)
                failed += due
                if !(error is Missed) { waiting = [] }
            }
        }
        if !Task.isCancelled { task = nil }
    }

    /// Some of the pages failed, though the server answered.
    private struct Missed: Error {}

    private func fetch(_ job: Job, leaving shown: String, _ session: Session) async throws {
        var paths: [String]
        switch job {
        case .everything: paths = Self.everything(accounts: Self.openAccounts(in: session.saved))
        case .ranges(let id): paths = Self.ranges(of: id)
        }
        paths.removeAll { $0 == shown }
        var complete = try await fetch(paths, session)
        if job == .everything, !isOld {
            // The overview that just came may list accounts there was no knowing of.
            let more = Self.openAccounts(in: session.saved).map { AccountDetail.path($0, range: nil) }.filter { $0 != shown && !paths.contains($0) }
            if try await !fetch(more, session) { complete = false }
        }
        if !complete { throw Missed() }
    }

    /// False when some page failed.
    private func fetch(_ paths: [String], _ session: Session) async throws -> Bool {
        var complete = true
        for start in stride(from: 0, to: paths.count, by: Self.most) {
            let asks = paths[start..<min(start + Self.most, paths.count)].map { PagesRequest.Ask(path: $0, tag: session.saved.read($0)?.tag) }
            let version = session.version
            let (pages, token) = try await session.run { c in (try await c.pages(asks), c.token) }
            guard !Task.isCancelled, session.version == version, session.client?.token == token else { throw CancellationError() }
            guard let pages else {
                isOld = true
                waiting = []
                return true
            }
            for page in pages {
                guard let ask = asks.first(where: { $0.path == page.path }) else { continue }
                if !Self.keep(page, sent: ask.tag, in: session.saved) { complete = false }
            }
        }
        return complete
    }

    /// As many as the server takes in one request.
    static let most = 100

    /// Puts one answer on the phone, unless a screen has loaded a newer one since it was asked for. False when the page failed.
    static func keep(_ page: PagesResult.Page, sent: String?, in saved: Saved) -> Bool {
        guard saved.read(page.path)?.tag == sent else { return true }
        // Gone, such as a deleted account.
        if page.status == 404 { saved.remove(page.path); return true }
        if page.status != nil { return false }
        if let body = page.body {
            let data = Data(body.utf8)
            guard (try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)) != nil else { return false }
            saved.write(page.path, data, tag: page.tag)
        } else if sent != nil {
            saved.confirm(page.path)
        }
        return true
    }

    /// Every tab, and each account's own page.
    static func everything(accounts: [Int]) -> [String] {
        Overview.ranges.map { Overview.path(range: $0.0) } + ["/retirement", "/cash", "/holdings", "/checkin", "/changes?by=month", "/changes?by=year"]
            + accounts.map { AccountDetail.path($0, range: nil) }
    }
    static func ranges(of account: Int) -> [String] { Overview.ranges.map { AccountDetail.path(account, range: $0.0) } }

    /// The account whose page this is.
    static func account(in path: String) -> Int? {
        let start = "/accounts/"
        return path.hasPrefix(start) ? Int(path.dropFirst(start.count).prefix { $0 != "?" }) : nil
    }

    /// The accounts still open, going by the newest overview on this phone.
    static func openAccounts(in saved: Saved) -> [Int] {
        let copies = Overview.ranges.compactMap { saved.read(Overview.path(range: $0.0)) }.sorted { $0.at > $1.at }
        let newest = copies.lazy.compactMap { try? Client.decode($0.data) as Overview }.first
        return newest?.accounts.filter { !$0.closed }.map(\.id) ?? []
    }
}
