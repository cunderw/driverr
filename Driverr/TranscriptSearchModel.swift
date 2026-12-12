import DriverrCore
import DriverrHerdr
import DriverrTranscript
import Foundation
import Observation

/// The transcript search behind the host list's search field: every agent pane on every
/// connected host, searched on the computer that holds its file.
///
/// **What is searched.**
///
/// - The panes in `SessionModel.tree`, not `reportedTree`. A machine two connected hosts show
///   is listed once there, so it is searched once (CLAUDE.md, "`SessionModel.tree` leaves
///   out a machine another connected host shows").
/// - For each pane, exactly the file its chat reads: the open chat's file when it has one,
///   or else a fresh resolve with the chat's pick. Never a sibling session file, because a
///   hit there would open a chat that does not hold it.
/// - A pane whose file cannot be told (no file, several candidates, a file gone since) is
///   counted in the footer, so no pane is dropped without a word. A pane with no agent, or
///   an agent with no transcript reader, is not counted: it has nothing to search.
///
/// **How.** The files are grouped by the reader that reaches them, one per host and one per
/// machine a core added. Each group is one command (`TranscriptReader.search`), and every
/// group runs at once. A group that fails is one named row. A cancelled search is not a
/// failure: a new submit, or clearing the field, cancels the one in flight.
@MainActor
@Observable
final class TranscriptSearchModel {
  enum Phase: Equatable {
    case idle
    /// The query was too short to send.
    case tooShort
    case searching(TranscriptSearchQuery)
    case done(TranscriptSearchQuery, TranscriptSearchResults)
  }

  private(set) var phase: Phase = .idle

  /// The search in flight, cancelled by the next submit or a clear.
  @ObservationIgnored private(set) var running: Task<Void, Never>?
  /// Which submit `phase` belongs to, so a cancelled search that returns late writes nothing.
  @ObservationIgnored private var generation = 0

  /// One connected host, as the search needs it. Built by `inputs(from:hosts:)`.
  struct Input {
    let id: DriverrCore.Host.ID
    let name: String
    /// The host's `SessionModel.tree` panes, in tree order.
    let panes: [Pane]
    /// The reader that reaches a pane's computer. See `PaneTranscriptCache.reader(for:)`.
    let reader: @MainActor (Pane) -> TranscriptReader
    /// What the pane's open chat already knows: its file, if it is showing one, and the
    /// reader's pick. Read through `existingModel(for:)`, which starts no fetch.
    let known: @MainActor (Pane) -> (file: TranscriptFile?, pick: TranscriptPick?)
  }

  /// Starts a search, cancelling any in flight.
  func submit(_ text: String, hosts: [Input], unconnectedHosts: Int) {
    running?.cancel()
    generation += 1
    guard let query = TranscriptSearchQuery(text) else {
      phase = .tooShort
      return
    }
    phase = .searching(query)
    let targets = hosts.map { host in
      HostTargets(
        id: host.id,
        name: host.name,
        panes: host.panes.compactMap { pane -> PaneTarget? in
          guard let agent = pane.agent, TranscriptAgent(of: agent) != nil else { return nil }
          let known = host.known(pane)
          return PaneTarget(
            pane: pane, reader: host.reader(pane), file: known.file, pick: known.pick)
        })
    }
    let mine = generation
    running = Task { [weak self] in
      let results = await Self.search(query, in: targets, unconnectedHosts: unconnectedHosts)
      guard !Task.isCancelled, let self, self.generation == mine else { return }
      self.phase = .done(query, results)
    }
  }

  /// Empties the field's results and cancels the search in flight.
  func clear() {
    running?.cancel()
    running = nil
    generation += 1
    phase = .idle
  }

  // MARK: - The search itself

  /// One agent pane, with the reader that reaches it and what its chat already knows.
  struct PaneTarget: Sendable {
    let pane: Pane
    let reader: TranscriptReader
    let file: TranscriptFile?
    let pick: TranscriptPick?
  }

  struct HostTargets: Sendable {
    let id: DriverrCore.Host.ID
    let name: String
    let panes: [PaneTarget]
  }

  /// A pane whose file is known, on the reader that reaches it.
  private struct Resolved: Sendable {
    let pane: Pane
    let file: TranscriptFile
  }

  /// What one pane's resolve came to.
  private enum Resolution: Sendable {
    case file(TranscriptFile)
    case skipped
    case failed(String)
    case cancelled
  }

  /// One reader's share of the search.
  private struct Group: Sendable {
    let machine: String?
    let reader: TranscriptReader
    var panes: [Resolved]
  }

  private enum GroupOutcome: Sendable {
    case hits([TranscriptSearchHit], skipped: Int)
    case failed(TranscriptSearchFailure)
    case cancelled
  }

  /// Every host at once, each group of files in one command.
  nonisolated static func search(
    _ query: TranscriptSearchQuery, in hosts: [HostTargets], unconnectedHosts: Int
  ) async -> TranscriptSearchResults {
    var hits: [TranscriptSearchHit] = []
    var failures: [TranscriptSearchFailure] = []
    var skipped = 0
    await withTaskGroup(of: (Int, [TranscriptSearchHit], [TranscriptSearchFailure], Int).self) {
      group in
      for (order, host) in hosts.enumerated() {
        group.addTask {
          let (found, failed, missed) = await search(query, on: host)
          return (order, found, failed, missed)
        }
      }
      var byHost: [(Int, [TranscriptSearchHit], [TranscriptSearchFailure], Int)] = []
      for await result in group { byHost.append(result) }
      // Host order, so the merge's tie-break and the failed rows do not depend on which host
      // answered first.
      for (_, found, failed, missed) in byHost.sorted(by: { $0.0 < $1.0 }) {
        hits += found
        failures += failed
        skipped += missed
      }
    }
    return TranscriptSearchResults(
      hits: hits, failures: failures, skippedPanes: skipped, unconnectedHosts: unconnectedHosts)
  }

  /// One host: resolve what is not known, group by reader, search each group.
  private nonisolated static func search(_ query: TranscriptSearchQuery, on host: HostTargets)
    async -> ([TranscriptSearchHit], [TranscriptSearchFailure], Int)
  {
    // Resolve every pane whose chat holds no file yet, all at once.
    let resolutions: [Resolution] = await withTaskGroup(of: (Int, Resolution).self) { group in
      for (index, target) in host.panes.enumerated() {
        group.addTask { (index, await resolve(target)) }
      }
      var out = [Resolution](repeating: .skipped, count: host.panes.count)
      for await (index, resolution) in group { out[index] = resolution }
      return out
    }

    var skipped = 0
    var failures: [String?: String] = [:]
    var groups: [Group] = []
    for (target, resolution) in zip(host.panes, resolutions) {
      let machine = target.reader.machine
      switch resolution {
      case .cancelled:
        return ([], [], 0)
      case .skipped:
        skipped += 1
      case .failed(let reason):
        // One row per reader, whichever pane failed first.
        if failures[machine] == nil { failures[machine] = reason }
      case .file(let file):
        if let index = groups.firstIndex(where: { $0.machine == machine }) {
          groups[index].panes.append(Resolved(pane: target.pane, file: file))
        } else {
          groups.append(
            Group(
              machine: machine, reader: target.reader,
              panes: [Resolved(pane: target.pane, file: file)]))
        }
      }
    }
    // A reader whose resolve failed is not searched; its row says why. That drops every pane
    // on it, even one whose open chat knew its file: a resolve throws on a channel failure,
    // and the search would fail on the same channel. Those panes are not counted in the
    // footer, because the failure row already covers them.
    groups.removeAll { failures[$0.machine] != nil }

    let outcomes: [GroupOutcome] = await withTaskGroup(of: (Int, GroupOutcome).self) { group in
      for (index, searched) in groups.enumerated() {
        group.addTask { (index, await search(query, in: searched, host: host)) }
      }
      var out = [GroupOutcome](repeating: .cancelled, count: groups.count)
      for await (index, outcome) in group { out[index] = outcome }
      return out
    }

    var hits: [TranscriptSearchHit] = []
    var failed = failures.keys
      .sorted { ($0 ?? "") < ($1 ?? "") }
      .map {
        TranscriptSearchFailure(
          hostID: host.id, hostName: host.name, machine: $0, reason: failures[$0] ?? "")
      }
    for outcome in outcomes {
      switch outcome {
      case .cancelled: return ([], [], 0)
      case .failed(let failure): failed.append(failure)
      case .hits(let found, let missing):
        hits += found
        skipped += missing
      }
    }
    return (hits, failed, skipped)
  }

  private nonisolated static func resolve(_ target: PaneTarget) async -> Resolution {
    if let file = target.file { return .file(file) }
    do {
      let resolution = try await target.reader.resolve(for: target.pane, pick: target.pick)
      guard let source = resolution.source else { return .skipped }
      return .file(source.file)
    } catch {
      return isCancellation(error) ? .cancelled : .failed(reason(for: error))
    }
  }

  /// One reader's files in one command. Two panes that read one file share its search.
  private nonisolated static func search(
    _ query: TranscriptSearchQuery, in group: Group, host: HostTargets
  ) async -> GroupOutcome {
    var paths: [String] = []
    var files: [TranscriptFile] = []
    for resolved in group.panes where !paths.contains(resolved.file.path) {
      paths.append(resolved.file.path)
      files.append(resolved.file)
    }
    let answer: TranscriptSearchAnswer
    do {
      answer = try await group.reader.search(query, in: files)
    } catch {
      if isCancellation(error) { return .cancelled }
      return .failed(
        TranscriptSearchFailure(
          hostID: host.id, hostName: host.name, machine: group.machine,
          reason: reason(for: error)))
    }
    var hits: [TranscriptSearchHit] = []
    var missing = 0
    for resolved in group.panes {
      guard let index = paths.firstIndex(of: resolved.file.path) else { continue }
      // A file gone since its chat read it cannot be told any more than an unresolved one.
      if answer.missing.contains(index) {
        missing += 1
        continue
      }
      for match in answer.matches where match.fileIndex == index {
        hits.append(
          TranscriptSearchHit(
            hostID: host.id, hostName: host.name, paneID: resolved.pane.id,
            paneTitle: resolved.pane.title,
            location: location(of: resolved.pane, machine: group.machine),
            filePath: resolved.file.path, match: match))
      }
    }
    return .hits(hits, skipped: missing)
  }

  /// The machine, when a core added it, and the working directory.
  nonisolated static func location(of pane: Pane, machine: String?) -> String {
    [machine, pane.directory].compactMap { $0?.isEmpty == false ? $0 : nil }
      .joined(separator: " · ")
  }

  /// `execute` folds every error that is not an `AppError` into `channelFailed`, so a
  /// cancellation is told by the task, as `TranscriptReader.resolve` tells it.
  private nonisolated static func isCancellation(_ error: any Error) -> Bool {
    Task.isCancelled || error is CancellationError || error as? AppError == .cancelled
  }

  private nonisolated static func reason(for error: any Error) -> String {
    (error as? AppError)?.errorDescription ?? error.localizedDescription
  }
}

// MARK: - From the registry

extension TranscriptSearchModel {
  /// The connected hosts' panes and readers, and how many saved hosts are not connected.
  ///
  /// From `ConnectionRegistry.paneSwitcherHosts()`, whose trees are each host's
  /// `SessionModel.tree`, so a machine two hosts show is searched once. Starts no read.
  static func inputs(
    from registry: ConnectionRegistry, hosts: [DriverrCore.Host]
  ) -> (hosts: [Input], unconnected: Int) {
    let connected = registry.paneSwitcherHosts()
      .filter(\.isConnected)
      .sorted { ($0.name, $0.id.uuidString) < ($1.name, $1.id.uuidString) }
    let searchable: [Input] = connected.compactMap { switcher in
      guard let transcripts = registry.existingModel(for: switcher.id)?.transcripts else {
        return nil
      }
      return Input(
        id: switcher.id,
        name: switcher.name,
        panes: switcher.tree.allPanes,
        reader: { transcripts.reader(for: $0) },
        known: { pane in
          let model = transcripts.existingModel(for: pane.id)
          return (model?.source?.file, model?.pick)
        }
      )
    }
    let connectedIDs = Set(connected.map(\.id))
    let unconnected = hosts.filter { !connectedIDs.contains($0.id) }.count
    return (searchable, unconnected)
  }
}

extension TerminalPresenter {
  /// A search result opens its pane on the chat at the matching turn, and the pane remembers
  /// chat, as Reply does. The composer is not focused: the reader came to read, and focusing it
  /// would jump to the newest turn.
  ///
  /// Through the pane switcher's cross-host pick, which does nothing for a host whose link
  /// has gone since the search. `show(.chat)` first, because it switches only a pane not
  /// already on chat. Then `remember`, because `show` records nothing for a pane that was
  /// already on chat, and Reply records chat under either setting.
  /// `query` is drawn in bold in the revealed turn.
  func openSearchResult(_ hit: TranscriptSearchHit, query: TranscriptSearchQuery? = nil) {
    present(hostID: hit.hostID, paneID: hit.paneID)
    guard let scene = request?.scene, scene.host.id == hit.hostID,
      scene.current == .pane(id: hit.paneID), scene.hasChatSurface(for: scene.current)
    else { return }
    scene.show(.chat)
    scene.model.surfaces.remember(.chat, for: hit.paneID)
    // The pane's own model, the one its chat reads (`TerminalScreen`). `reportedTree`, because
    // this holds a pane open (CLAUDE.md).
    guard let pane = scene.model.session?.reportedTree.pane(id: hit.paneID),
      let transcripts = scene.model.transcripts
    else { return }
    transcripts.model(for: pane).reveal(
      PaneTranscriptModel.RevealTarget(
        recordID: hit.match.recordID, filePath: hit.filePath,
        speechRecordsAfter: hit.match.speechRecordsAfter, recordedAt: hit.match.timestamp,
        query: query))
  }
}
