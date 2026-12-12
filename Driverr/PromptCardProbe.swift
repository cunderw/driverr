import DriverrCore

/// What the chat would offer each blocked pane, read once per time the pane blocks.
///
/// One read per pane and witness, shared by everything that asks: the Live Activity's
/// Approve and Deny, and a notification's. A read takes a transcript page and maybe a screen,
/// so it is not repeated on every poll. `PermissionPromptCard.verdict` checks the prompt
/// again before anything is sent, so an old read can cost a refusal, never a wrong answer.
///
/// A read that comes back `nil` is kept too, whether the pane has no permission prompt or the
/// read failed. Reading again on every poll would cost a transcript page every three seconds
/// for a pane waiting on any other question. The pane gets a fresh read the next time it
/// blocks, on a new link (`ConnectionModel` resets the probe there), and after a refused tap
/// (`forget`).
@MainActor
final class PromptCardProbe {
  /// The read itself. Set by the owner, because it goes through the owner's connection.
  /// `nil` reads nothing and finds no card.
  var read: (@MainActor (Pane) async -> PermissionPromptCard?)?

  /// Told when a read lands with a card, so the Live Activity can be drawn again with the
  /// buttons.
  var onCardLanded: (@MainActor () -> Void)?

  private struct Entry {
    let witness: String
    let token: Int
    let task: Task<PermissionPromptCard?, Never>
    /// `.some` once the read has landed, holding what it found.
    var result: PermissionPromptCard??
  }

  private var entries: [String: Entry] = [:]
  private var nextToken = 0

  /// The cards that have landed, by pane id, for the Live Activity's observation.
  var cards: [String: PermissionPromptCard] {
    entries.compactMapValues { $0.result ?? nil }
  }

  /// Reads each pane in `blocked` that has no read on its witness, and forgets every pane
  /// not in it, so a pane that blocks again is read again.
  func track(blocked: [Pane]) {
    let witnesses = Dictionary(
      blocked.map { ($0.id, Self.witness(of: $0)) }, uniquingKeysWith: { first, _ in first })
    for (id, entry) in entries where witnesses[id] != entry.witness {
      entry.task.cancel()
      entries[id] = nil
    }
    for pane in blocked { _ = entry(for: pane) }
  }

  /// The card for `pane`, from the read already taken on its witness or a new one.
  func card(for pane: Pane) async -> PermissionPromptCard? {
    await entry(for: pane).task.value
  }

  /// What the read for `pane` found, waiting at most `budget` for it: `.some` with the card or
  /// `nil` once it lands, `nil` when it did not land in time. The read is left to finish on
  /// its own, as `BlockedPaneNotifier` leaves its reads, because nothing under it checks
  /// cancellation.
  func card(for pane: Pane, within budget: Duration) async -> PermissionPromptCard?? {
    // No time left: what has landed, and no new read.
    guard budget > .zero else {
      guard let entry = entries[pane.id], entry.witness == Self.witness(of: pane) else {
        return nil
      }
      return entry.result
    }
    let read = entry(for: pane)
    if let result = read.result { return result }
    return await withCheckedContinuation { continuation in
      let race = ProbeRace(continuation)
      Task { @MainActor in race.settle(.some(await read.task.value)) }
      race.deadline = Task { @MainActor in
        try? await Task.sleep(for: budget)
        guard !Task.isCancelled else { return }
        race.settle(nil)
      }
    }
  }

  /// Forgets the read for `paneID`, so the next `track` reads the pane again. For a tap the
  /// app refused because the prompt changed: the read behind the card's buttons is wrong.
  func forget(_ paneID: String) {
    entries[paneID]?.task.cancel()
    entries[paneID] = nil
  }

  /// Forgets every read, for a connection that went away or a new link.
  func reset() {
    for entry in entries.values { entry.task.cancel() }
    entries = [:]
  }

  /// What an entry is keyed on besides the pane id. A pane with no witness is read like any
  /// other, and the read itself refuses it a card (`PermissionPromptCard.card`).
  private static func witness(of pane: Pane) -> String { pane.sessionWitness ?? "" }

  /// The entry for `pane` on its witness, started now when there is none.
  private func entry(for pane: Pane) -> Entry {
    let witness = Self.witness(of: pane)
    if let entry = entries[pane.id], entry.witness == witness { return entry }
    entries[pane.id]?.task.cancel()
    nextToken += 1
    let token = nextToken
    let read = read
    let task = Task { @MainActor [weak self] in
      let card = await read?(pane)
      self?.land(card, paneID: pane.id, token: token)
      return card
    }
    let entry = Entry(witness: witness, token: token, task: task, result: nil)
    entries[pane.id] = entry
    return entry
  }

  private func land(_ card: PermissionPromptCard?, paneID: String, token: Int) {
    // A pane forgotten or read again since this read started keeps its newer entry.
    guard entries[paneID]?.token == token else { return }
    entries[paneID]?.result = .some(card)
    if card != nil { onCardLanded?() }
  }
}

/// A read and a deadline, resolved once by whichever comes first. The shape of
/// `BlockedPaneNotifier`'s `PromptReadRace`, which is private to that file.
@MainActor
private final class ProbeRace {
  private var continuation: CheckedContinuation<PermissionPromptCard??, Never>?
  var deadline: Task<Void, Never>?

  init(_ continuation: CheckedContinuation<PermissionPromptCard??, Never>) {
    self.continuation = continuation
  }

  func settle(_ result: PermissionPromptCard??) {
    guard let continuation else { return }
    self.continuation = nil
    deadline?.cancel()
    deadline = nil
    continuation.resume(returning: result)
  }
}
