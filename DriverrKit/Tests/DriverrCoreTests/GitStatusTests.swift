import Foundation
import Testing

@testable import DriverrCore

/// The git state of a pane's directory: the command, the parse of git's own output and the
/// text a row shows.
///
/// The porcelain fixtures are real `git --no-optional-locks status --porcelain=v2 --branch`
/// output, captured from git 2.55 in a scratch repository with a bare remote.
@Suite("GitStatus")
struct GitStatusTests {
  private static let marker = "driverr-git-status"

  /// The command the exec channel hands the login shell, for a `cd` argument already quoted.
  private static func expected(_ cdArgument: String) -> String {
    "sh -c "
      + HookInstallCommands.loginShellQuoted(
        "cd -- \(cdArgument) >/dev/null && printf '\\n%s\\n' \(marker) && "
          + "git --no-optional-locks status --porcelain=v2 --branch")
  }

  /// What the command prints on success: a line break, the marker, then git's output.
  private static func output(_ porcelain: String, banner: String = "", exitStatus: Int = 0) -> CommandResult {
    CommandResult(
      standardOutput: banner + "\n" + marker + "\n" + porcelain, standardError: "", exitStatus: exitStatus)
  }

  // MARK: Captured porcelain

  private static let clean = """
    # branch.oid 00f3d71084a1407906ac0d85ab6fae5a74335f4b
    # branch.head main
    # branch.upstream origin/main
    # branch.ab +0 -0

    """

  private static let dirty = """
    # branch.oid 00f3d71084a1407906ac0d85ab6fae5a74335f4b
    # branch.head main
    # branch.upstream origin/main
    # branch.ab +0 -0
    1 .M N... 100644 100644 100644 78981922613b2afb6025042ff6bd878ac1994e85 78981922613b2afb6025042ff6bd878ac1994e85 a

    """

  private static let untrackedOnly = """
    # branch.oid 00f3d71084a1407906ac0d85ab6fae5a74335f4b
    # branch.head main
    # branch.upstream origin/main
    # branch.ab +0 -0
    ? new

    """

  private static let aheadTwo = """
    # branch.oid 32959c9b8a7a664ec03042a88f4fb1696153763c
    # branch.head main
    # branch.upstream origin/main
    # branch.ab +2 -0

    """

  private static let diverged = """
    # branch.oid 3f1802fd32024d2fe302b87e3a7d21ba1e50665f
    # branch.head main
    # branch.upstream origin/main
    # branch.ab +1 -2

    """

  private static let noUpstream = """
    # branch.oid 32959c9b8a7a664ec03042a88f4fb1696153763c
    # branch.head nou

    """

  /// The upstream branch was deleted on the remote and pruned: git names it and gives no count.
  private static let goneUpstream = """
    # branch.oid 32959c9b8a7a664ec03042a88f4fb1696153763c
    # branch.head gone
    # branch.upstream origin/gone

    """

  private static let detached = """
    # branch.oid 967c1a0fd348b1212d4249db82fc1d3d40db5b79
    # branch.head (detached)

    """

  private static let initial = """
    # branch.oid (initial)
    # branch.head main

    """

  private static let initialUntracked = """
    # branch.oid (initial)
    # branch.head main
    ? a

    """

  // MARK: Command and quoting

  @Test("the command enters the directory, prints the marker and runs git without optional locks, under `sh -c`")
  func plainPath() {
    #expect(GitStatus.command(for: "/srv/app") == Self.expected("/srv/app"))
  }

  @Test("a leading tilde is the home directory, written with $HOME")
  func tilde() {
    #expect(GitStatus.command(for: "~") == Self.expected(#""$HOME""#))
    #expect(GitStatus.command(for: "~/dev/driverr") == Self.expected(#""$HOME"/dev/driverr"#))
  }

  @Test("a quote and a backslash in a path cannot end the quoting")
  func quoteAndBackslash() {
    #expect(GitStatus.command(for: #"/srv/it's\x"#) == Self.expected(#"'/srv/it'\''s\x'"#))
  }

  // MARK: Parse

  @Test("a clean branch level with its upstream has no changes and no arrows")
  func cleanBranch() {
    let status = GitStatus.parse(Self.output(Self.clean))
    #expect(
      status == GitStatus(head: .branch("main"), upstream: "origin/main", ahead: 0, behind: 0, hasChanges: false))
    #expect(status?.headText == "main")
    #expect(status?.syncText == nil)
    #expect(status?.accessibilityLabel == "Branch main")
  }

  @Test("a modified file is a change")
  func modified() {
    #expect(GitStatus.parse(Self.output(Self.dirty))?.hasChanges == true)
  }

  @Test("an untracked file alone is a change, because an agent's new file is one")
  func untrackedOnly() {
    #expect(GitStatus.parse(Self.output(Self.untrackedOnly))?.hasChanges == true)
  }

  @Test("commits ahead show an up arrow and nothing for zero behind")
  func ahead() {
    let status = GitStatus.parse(Self.output(Self.aheadTwo))
    #expect(status?.ahead == 2)
    #expect(status?.behind == 0)
    #expect(status?.syncText == "↑2")
    #expect(status?.accessibilityLabel == "Branch main, 2 ahead")
  }

  @Test("a branch both ahead and behind shows both arrows")
  func divergedBranch() {
    let status = GitStatus.parse(Self.output(Self.diverged))
    #expect(status?.syncText == "↑1 ↓2")
    #expect(status?.accessibilityLabel == "Branch main, 1 ahead, 2 behind")
  }

  @Test("a branch with no upstream has no counts")
  func noUpstreamBranch() {
    #expect(
      GitStatus.parse(Self.output(Self.noUpstream))
        == GitStatus(head: .branch("nou"), upstream: nil, ahead: nil, behind: nil, hasChanges: false))
  }

  @Test("an upstream gone from the remote is named but has no counts, so no arrows")
  func goneUpstreamBranch() {
    let status = GitStatus.parse(Self.output(Self.goneUpstream))
    #expect(status?.upstream == "origin/gone")
    #expect(status?.ahead == nil)
    #expect(status?.syncText == nil)
  }

  @Test("a detached head is the commit, shown by its short id")
  func detachedHead() {
    let status = GitStatus.parse(Self.output(Self.detached))
    #expect(status?.head == .detached(oid: "967c1a0fd348b1212d4249db82fc1d3d40db5b79"))
    #expect(status?.headText == "detached 967c1a0")
    #expect(status?.accessibilityLabel == "Detached at 967c1a0")
  }

  @Test("a repository with no commit yet is on its branch")
  func initialCommit() {
    #expect(GitStatus.parse(Self.output(Self.initial))?.head == .branch("main"))
    #expect(GitStatus.parse(Self.output(Self.initialUntracked))?.hasChanges == true)
  }

  @Test("an rc file's banner before the marker is skipped, with or without a final newline or a CR")
  func banner() {
    let expected = GitStatus.parse(Self.output(Self.dirty))
    #expect(expected != nil)
    #expect(GitStatus.parse(Self.output(Self.dirty, banner: "Welcome\n# branch.head evil\n")) == expected)
    #expect(GitStatus.parse(Self.output(Self.dirty, banner: "no newline")) == expected)
    #expect(GitStatus.parse(Self.output(Self.dirty, banner: "Welcome\r")) == expected)
  }

  @Test("a change and a sync count together read in words in a fixed order")
  func wordsOrder() {
    let status = GitStatus(head: .branch("feat/x"), upstream: "origin/feat/x", ahead: 3, behind: 1, hasChanges: true)
    #expect(status.accessibilityLabel == "Branch feat/x, uncommitted changes, 3 ahead, 1 behind")
  }

  // MARK: Failures are nil

  @Test("not a repository (exit 128) is nil")
  func notARepository() {
    let result = CommandResult(
      standardOutput: "\n\(Self.marker)\n",
      standardError: "fatal: not a git repository (or any of the parent directories): .git\n",
      exitStatus: 128)
    #expect(GitStatus.parse(result) == nil)
  }

  @Test("no git on the host (exit 127) is nil")
  func noGit() {
    let result = CommandResult(
      standardOutput: "\n\(Self.marker)\n", standardError: "sh: 1: git: not found\n", exitStatus: 127)
    #expect(GitStatus.parse(result) == nil)
  }

  @Test("a failed cd prints no marker and is nil, even with exit 0 from a strange shell")
  func noMarker() {
    #expect(GitStatus.parse(CommandResult(standardOutput: Self.clean, standardError: "", exitStatus: 0)) == nil)
  }

  @Test("empty output is nil")
  func emptyOutput() {
    #expect(GitStatus.parse(CommandResult(standardOutput: "", standardError: "", exitStatus: 0)) == nil)
    #expect(GitStatus.parse(Self.output("")) == nil)
  }

  @Test("a thrown runner is nil")
  func thrownRunner() async {
    struct Failure: Error {}
    let status = await GitStatus.read(directory: "~/dev/x") { _ in throw Failure() }
    #expect(status == nil)
  }

  // MARK: The fake

  @Test("the fake answers its repositories' commands exactly, refuses other directories and ignores other commands")
  func fake() async {
    let repository = GitStatus(head: .branch("main"), upstream: "origin/main", ahead: 2, behind: 0, hasChanges: true)
    let detached = GitStatus(head: .detached(oid: "a1b2c3d4e5f6"), hasChanges: false)
    let fake = FakeGitHost(repositories: ["~/dev/driverr": repository, "~/dev/tower": detached])

    #expect(await GitStatus.read(directory: "~/dev/driverr") { fake.answer($0)! } == repository)
    #expect(await GitStatus.read(directory: "~/dev/tower") { fake.answer($0)! } == detached)
    #expect(await GitStatus.read(directory: "~/wiki") { fake.answer($0)! } == nil)
    #expect(fake.answer(GitStatus.command(for: "~/wiki"))?.exitStatus == 128)
    #expect(fake.answer(LoginShell.posix(GitStatus.command(for: "~/dev/driverr")))?.exitStatus == 128)
    #expect(fake.answer("uname -s") == nil)
  }
}
