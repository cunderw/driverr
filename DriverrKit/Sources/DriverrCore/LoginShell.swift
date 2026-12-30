import Foundation

/// How a scripted command reaches a host's login shell.
///
/// An SSH exec channel hands its command to the user's login shell, which can be fish, or
/// PowerShell on Windows. The shells disagree about a single-quoted word that holds a `'` or a
/// `\`: fish reads `\` as an escape, and PowerShell writes a quote as `''`, not `'\''`.
///
/// `posix(_:)` sends the whole script as one `sh -c` word with neither problem. bash, zsh,
/// dash, fish and PowerShell 7.3 or later all read that word back unchanged, and `sh` then runs
/// the script with POSIX rules. Every command Driverr writes reaches the login shell through
/// this function. The Run box on the host screen does not: the user types that command for their
/// own shell.
public enum LoginShell {
  /// `script` as a command that any supported login shell hands to `sh` unchanged.
  ///
  /// A script with no `'` and no `\` goes as it is. Any other is written as `printf %b` escapes
  /// that `sh` expands and runs. The `\0ooo` form is the one POSIX defines for `%b`. `eval`
  /// rather than a pipe into `sh`, because some scripts read standard input. The substitution
  /// drops trailing line breaks, which mean nothing at the end of a script.
  public static func posix(_ script: String) -> String {
    guard script.unicodeScalars.contains(where: { $0 == "'" || $0 == "\\" }) else { return "sh -c '\(script)'" }
    var word = opening
    for scalar in script.unicodeScalars {
      if let escape = escapes.first(where: { $0.scalar == scalar }) {
        word += escape.text
      } else {
        word.unicodeScalars.append(scalar)
      }
    }
    return "sh -c '\(word)\(closing)'"
  }

  private static let opening = #"eval "$(printf %b ""#
  private static let closing = #"")""#

  /// The two quotes, and what `sh` expands inside double quotes. The backslash is last, so
  /// `unwrapped(_:)` cannot make a new escape out of one it has just decoded.
  private static let escapes: [(scalar: Unicode.Scalar, text: String)] = [
    ("'", #"\0047"#), ("\"", #"\0042"#), ("$", #"\0044"#), ("`", #"\0140"#), ("\\", #"\0134"#),
  ]

  #if DEBUG
    /// The script inside `posix(_:)`'s command, for the fakes that answer one. `nil` when the
    /// command is not `sh -c` and one single-quoted word.
    public static func script(of command: String) -> String? {
      let prefix = "sh -c '"
      guard command.hasPrefix(prefix), command.hasSuffix("'"), command.count > prefix.count else { return nil }
      return unwrapped(String(command.dropFirst(prefix.count).dropLast()))
    }

    /// The script inside the word that `sh -c` was given, once a shell has removed its quotes.
    public static func unwrapped(_ word: String) -> String {
      guard word.hasPrefix(opening), word.hasSuffix(closing) else { return word }
      return escapes.reduce(String(word.dropFirst(opening.count).dropLast(closing.count))) {
        $0.replacingOccurrences(of: $1.text, with: String($1.scalar))
      }
    }
  #endif
}
