import Foundation

/// The git state of one agent pane's working directory: the branch, whether anything is
/// uncommitted, and how far the branch is from its upstream.
///
/// `command(for:)` builds one shell command and `parse(_:)` reads its output. The two live
/// together so the output shape has one owner, as in `DirectoryListing`.
///
/// **Every failure is `nil`, never an error.** A directory that is not a repository, a host
/// with no git and a command that fails all show nothing. A pane's git state is a hint beside
/// the pane, not something the user asked for, so it never draws an error card.
public struct GitStatus: Hashable, Sendable {
  /// What `HEAD` points at.
  public enum Head: Hashable, Sendable {
    /// A branch, by its short name. A repository with no commit yet is on its branch too.
    case branch(String)
    /// No branch: `HEAD` is the commit `oid`, in full.
    case detached(oid: String)
  }

  public let head: Head
  /// The upstream branch, such as `origin/main`, or `nil` when the branch has none.
  public let upstream: String?
  /// Commits on the branch that its upstream does not have. `nil` when git reported no
  /// count: no upstream, or an upstream that has gone from the remote.
  public let ahead: Int?
  /// Commits on the upstream that the branch does not have. `nil` as for `ahead`.
  public let behind: Int?
  /// Whether anything in the working tree or the index differs from `HEAD`. Untracked files
  /// count, because a file an agent creates is a change.
  public let hasChanges: Bool

  public init(head: Head, upstream: String? = nil, ahead: Int? = nil, behind: Int? = nil, hasChanges: Bool) {
    self.head = head
    self.upstream = upstream
    self.ahead = ahead
    self.behind = behind
    self.hasChanges = hasChanges
  }

  /// The line that opens the output, on a line of its own.
  static let marker = "driverr-git-status"

  /// The shell command that reads the git state of `directory`.
  ///
  /// `--no-optional-locks`, because a plain `git status` takes `index.lock` when it can, to
  /// refresh the index. A TUI host is read every three seconds, and a lock held then can fail
  /// the agent's own git command in that pane.
  ///
  /// The directory is written as `DirectoryListing` writes it: a leading `~` is `"$HOME"`,
  /// because a quoted `~` does not expand, and herdr reports paths under home that way.
  public static func command(for directory: String) -> String {
    LoginShell.posix(
      "cd -- \(DirectoryListing.cdArgument(directory)) >/dev/null && printf '\\n%s\\n' \(marker) && "
        + "git --no-optional-locks status --porcelain=v2 --branch"
    )
  }

  /// Reads `directory` through `run`, or `nil` for any failure, a thrown one included.
  ///
  /// `run` must hand the command to the login shell as it is, because the command already
  /// carries its own `sh -c`.
  public static func read(directory: String, run: CommandRunner) async -> GitStatus? {
    guard let result = try? await run(command(for: directory)) else { return nil }
    return parse(result)
  }

  /// Reads the output of `command(for:)`, or `nil` when it holds no git state.
  ///
  /// `nil` for a non-zero exit (128 is not a repository or one git refuses to read, 127 is no
  /// git), for output with no marker (the `cd` failed), and for output with no
  /// `# branch.head` line. The parse starts after the marker, because an rc file can print
  /// before the command does.
  public static func parse(_ result: CommandResult) -> GitStatus? {
    // By line, not by searching for "\n<marker>\n": a banner line that ends in "\r" makes
    // "\r\n" one `Character`, and a search for "\n" would miss it.
    let lines = result.standardOutput.split(whereSeparator: \.isNewline)
    guard result.succeeded, let markerLine = lines.firstIndex(of: Substring(marker)) else { return nil }

    var oid: String?
    var headName: String?
    var upstream: String?
    var ahead: Int?
    var behind: Int?
    var hasChanges = false
    for line in lines[lines.index(after: markerLine)...] {
      if let value = line.value(after: "# branch.oid ") {
        oid = value
      } else if let value = line.value(after: "# branch.head ") {
        headName = value
      } else if let value = line.value(after: "# branch.upstream ") {
        upstream = value
      } else if let value = line.value(after: "# branch.ab ") {
        // `+<ahead> -<behind>`.
        let counts = value.split(separator: " ")
        if counts.count == 2, counts[0].hasPrefix("+"), counts[1].hasPrefix("-"),
          let a = Int(counts[0].dropFirst()), let b = Int(counts[1].dropFirst())
        {
          ahead = a
          behind = b
        }
      } else if ["1 ", "2 ", "u ", "? "].contains(where: { line.hasPrefix($0) }) {
        // Changed, renamed or copied, unmerged, untracked.
        hasChanges = true
      }
    }

    guard let headName, !headName.isEmpty else { return nil }
    let head: Head
    if headName == "(detached)" {
      guard let oid, oid != "(initial)", !oid.isEmpty else { return nil }
      head = .detached(oid: oid)
    } else {
      head = .branch(headName)
    }
    return GitStatus(head: head, upstream: upstream, ahead: ahead, behind: behind, hasChanges: hasChanges)
  }

  // MARK: - Presentation

  /// How many characters of a detached commit are shown, as `git log --oneline` shows them.
  static let shortOIDLength = 7

  /// The branch's name, or `detached` and the commit's short id.
  public var headText: String {
    switch head {
    case .branch(let name): name
    case .detached(let oid): "detached \(oid.prefix(Self.shortOIDLength))"
    }
  }

  /// The distance from the upstream as arrows, such as `↑2 ↓1`, or `nil` when there is
  /// nothing to say: no upstream, no count, or level with it.
  public var syncText: String? {
    var parts: [String] = []
    if let ahead, ahead > 0 { parts.append("↑\(ahead)") }
    if let behind, behind > 0 { parts.append("↓\(behind)") }
    return parts.isEmpty ? nil : parts.joined(separator: " ")
  }

  /// The same facts in words, because the arrows and the changed mark read as symbols.
  public var accessibilityLabel: String {
    var parts: [String]
    switch head {
    case .branch(let name): parts = ["Branch \(name)"]
    case .detached(let oid): parts = ["Detached at \(oid.prefix(Self.shortOIDLength))"]
    }
    if hasChanges { parts.append("uncommitted changes") }
    if let ahead, ahead > 0 { parts.append("\(ahead) ahead") }
    if let behind, behind > 0 { parts.append("\(behind) behind") }
    return parts.joined(separator: ", ")
  }
}

extension Substring {
  /// The rest of the line after `prefix`, or `nil` when it does not start with it.
  fileprivate func value(after prefix: String) -> String? {
    hasPrefix(prefix) ? String(dropFirst(prefix.count)) : nil
  }
}
