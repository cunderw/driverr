import DriverrCore
import Foundation

/// Where Claude Code keeps a session's transcript. The project directory is a pure
/// function of the pane's `cwd`, so only picking the file inside it needs herdr's
/// `agent_session` integration.
enum ClaudeProjects {
  /// Claude Code's own name for a working directory: every character that is not an
  /// ASCII letter or digit becomes `-`, so `C:\Users\me` is `C--Users-me`.
  ///
  /// A trailing slash is dropped first, so `/x/y` and `/x/y/` give one answer. Nothing else
  /// is resolved: a relative or `~` path yields a slug for a directory that does not
  /// exist, and the resolver truthfully finds no files. Expanding `~` would mean guessing
  /// the host's home directory from the phone.
  static func slug(forWorkingDirectory directory: String) -> String {
    var path = directory
    while path.count > 1, path.hasSuffix("/") { path.removeLast() }
    // Per UTF-16 unit, as Claude Code's JavaScript replaces them.
    return String(
      decoding: path.utf16.map { unit in
        switch unit {
        case 0x30...0x39, 0x41...0x5A, 0x61...0x7A: unit
        default: 0x2D
        }
      }, as: UTF16.self)
  }

  /// Where the project directories live, as a shell fragment the host expands. Claude Code's
  /// configuration directory, `${CLAUDE_CONFIG_DIR:-$HOME/.claude}`, as
  /// `AgentIntegration.claudeCode` resolves it, because the login account need not be the one
  /// named in a pane's `cwd`.
  ///
  /// The variable only counts if the shell that runs the command has it. A variable exported
  /// only in an interactive shell's rc file does not reach a non-interactive SSH shell.
  static let root = "\(AgentIntegration.claudeCode.configDirectory)/projects"

  static let fileExtension = "jsonl"
}
