import DriverrCore
import DriverrHerdr
import Foundation
import Observation

/// The git state of one connection's agent panes, by the computer and directory they are in.
///
/// Read after each pane-list read, and never more often: `refresh(panes:)` runs one pass at a
/// time, and reads that land during a pass make one trailing pass with the newest panes, not
/// one each. Two panes in one directory on one computer are asked once.
///
/// Its own store, not a field on `Pane`, because the tree is replaced on every read and `Pane`
/// feeds `hasMoved` and `sessionWitness`.
///
/// A pass publishes once, when it ends, and only if something differs, so a row does not
/// redraw on every poll and a line that is there does not blink while it is re-read.
@MainActor
@Observable
final class PaneGitStates {
  /// The computer a directory is on: `nil` for the SSH host itself, or the machine a
  /// herdr-core added (`CorePaneID.machine(of:)`).
  struct Key: Hashable {
    let machine: String?
    let directory: String
  }

  private(set) var statuses: [Key: GitStatus] = [:]

  /// The runner for a pane's computer, or `nil` with no way to reach it. Called on the main
  /// actor once per directory per pass.
  @ObservationIgnored private let runner: @MainActor (Pane) -> CommandRunner?
  @ObservationIgnored private var isRunning = false
  /// The newest panes asked for while a pass ran. One trailing pass reads them.
  @ObservationIgnored private var pending: [Pane]?

  /// How many directories are read at once.
  static let concurrentReads = 4

  init(runner: @escaping @MainActor (Pane) -> CommandRunner?) {
    self.runner = runner
  }

  /// The git state of `pane`'s directory, or `nil` for a shell, a pane with no directory, or a
  /// directory with no git state to show.
  func status(for pane: Pane) -> GitStatus? {
    guard Self.isRead(pane) else { return nil }
    return Self.key(for: pane).flatMap { statuses[$0] }
  }

  /// Reads the git state of every agent pane in `panes` that is not a mirror, and forgets
  /// every directory no longer among them.
  ///
  /// Returns at once when a pass is under way: the pass reads `panes` when it ends. Returns
  /// after the last pass otherwise.
  func refresh(panes: [Pane]) async {
    guard !isRunning else {
      pending = panes
      return
    }
    isRunning = true
    defer { isRunning = false }
    var next: [Pane]? = panes
    while let current = next {
      pending = nil
      await pass(current)
      next = pending
    }
  }

  private func pass(_ panes: [Pane]) async {
    var jobs: [(Key, CommandRunner?)] = []
    var seen = Set<Key>()
    for pane in panes where Self.isRead(pane) {
      guard let key = Self.key(for: pane), seen.insert(key).inserted else { continue }
      jobs.append((key, runner(pane)))
    }

    var read: [Key: GitStatus] = [:]
    await withTaskGroup(of: (Key, GitStatus?).self) { group in
      var queued = jobs[...]
      func addNext() {
        guard let (key, run) = queued.popFirst() else { return }
        group.addTask {
          guard let run else { return (key, nil) }
          return (key, await GitStatus.read(directory: key.directory, run: run))
        }
      }
      for _ in 0..<Self.concurrentReads { addNext() }
      for await (key, status) in group {
        if let status { read[key] = status }
        addNext()
      }
    }
    if read != statuses { statuses = read }
  }

  /// Agent panes only, as the issue asks, and not a mirror, whose panes are listed on their own.
  private static func isRead(_ pane: Pane) -> Bool {
    pane.agent != nil && !pane.isMirror
  }

  private static func key(for pane: Pane) -> Key? {
    guard let directory = pane.directory, !directory.isEmpty else { return nil }
    return Key(machine: CorePaneID.machine(of: pane.id), directory: directory)
  }
}
