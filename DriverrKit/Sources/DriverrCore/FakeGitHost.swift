#if DEBUG
import Foundation

/// A host's git repositories, answering `GitStatus.command(for:)` the way `sh` and git on the
/// host would. For tests and UI runs, where there is no shell.
///
/// A command is recognised by exact equality with `GitStatus.command(for:)` for a directory
/// the fake knows, so a command wrapped a second time is not recognised. Any other git status
/// command answers as a directory that is not a repository. A command that is not a git
/// status command is not answered at all, so a caller can pass it on to another fake.
public struct FakeGitHost: Sendable {
  /// Each repository's state, by the directory string a pane reports.
  public let repositories: [String: GitStatus]

  public init(repositories: [String: GitStatus]) {
    self.repositories = repositories
  }

  /// The answer to `command`, or `nil` when it is not a git status command.
  public func answer(_ command: String) -> CommandResult? {
    guard command.contains(GitStatus.marker) else { return nil }
    guard let status = repositories.first(where: { GitStatus.command(for: $0.key) == command })?.value
    else {
      return CommandResult(
        standardOutput: "\n\(GitStatus.marker)\n",
        standardError: "fatal: not a git repository (or any of the parent directories): .git\n",
        exitStatus: 128)
    }
    return CommandResult(
      standardOutput: "\n\(GitStatus.marker)\n" + Self.porcelain(status), standardError: "", exitStatus: 0)
  }

  /// `status` as `git status --porcelain=v2 --branch` prints it, with one entry standing for
  /// every change.
  static func porcelain(_ status: GitStatus) -> String {
    var lines: [String] = []
    switch status.head {
    case .branch(let name):
      lines.append("# branch.oid 0123456789abcdef0123456789abcdef01234567")
      lines.append("# branch.head \(name)")
    case .detached(let oid):
      lines.append("# branch.oid \(oid)")
      lines.append("# branch.head (detached)")
    }
    if let upstream = status.upstream { lines.append("# branch.upstream \(upstream)") }
    if let ahead = status.ahead, let behind = status.behind { lines.append("# branch.ab +\(ahead) -\(behind)") }
    if status.hasChanges { lines.append("? notes.md") }
    return lines.map { $0 + "\n" }.joined()
  }
}
#endif
