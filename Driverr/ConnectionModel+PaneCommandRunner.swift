import DriverrCore
import DriverrHerdr

extension ConnectionModel {
  /// The runner for a scripted command about one pane's files, or `nil` with no way to reach
  /// the computer the pane is on.
  ///
  /// **The one place this rule lives.** Every feature that reads a pane's files (the file
  /// viewer, and the next one) asks here, so none of them can send a command to the wrong
  /// computer:
  ///
  /// - A pane on a machine a herdr-core added runs on that machine, through the core's
  ///   `machine.exec` (`HerdrControl.commandRunner(forPane:)`). With no live link to the
  ///   core it is `nil`, never the SSH host's own shell, whose files are another computer's.
  /// - Every other pane is on the SSH host, so it gets `hostCommandRunner()`.
  ///
  /// The command must already wrap itself in `sh -c` (`LoginShell.posix`). Both runners hand
  /// it on as it is: `machine.exec` gives the line to the machine's `sh -c`, and the host's
  /// exec channel gives it to the login shell.
  func commandRunner(forPane id: String) -> CommandRunner? {
    if CorePaneID.machine(of: id) != nil {
      return liveHerdr?.commandRunner(forPane: id)
    }
    return hostCommandRunner()
  }
}
