#if DEBUG
import Foundation

/// A host's files, answering `FileExcerpt.command(for:)` the way `sh` on the host would. For
/// tests and UI runs, where there is no shell.
///
/// A command is recognised by exact equality with `FileExcerpt.command(for:)` for a path the
/// fake knows, so a command wrapped a second time is not recognised. Any other read command
/// answers as a missing file. A command that is not a read is not answered at all, so a
/// caller can pass it on to another fake.
public struct FakeFileHost: Sendable {
  /// The login account's home folder, which a `~/…` path resolves against.
  public let home: String
  /// Each text file's content, by absolute path.
  public let files: [String: String]
  /// Files whose start holds a NUL byte, by absolute path, with their size in bytes.
  public let binaries: [String: Int]
  /// How long each answer takes, so a capture can see the viewer read.
  public let delay: Duration

  public init(
    home: String, files: [String: String], binaries: [String: Int] = [:], delay: Duration = .zero
  ) {
    self.home = home
    self.files = files
    self.binaries = binaries
    self.delay = delay
  }

  /// The answer to `command`, after `delay`, or `nil` when it is not a read command.
  public func run(_ command: String) async throws -> CommandResult? {
    guard command.contains(FileExcerpt.marker) else { return nil }
    if delay > .zero { try await Task.sleep(for: delay) }
    return answer(command)
  }

  /// The answer to `command` at once, or `nil` when it is not a read command.
  public func answer(_ command: String) -> CommandResult? {
    guard command.contains(FileExcerpt.marker) else { return nil }
    guard let path = knownPaths.first(where: { FileExcerpt.command(for: $0.requested) == command })?.resolved
    else { return CommandResult(standardOutput: "", standardError: "", exitStatus: FileExcerpt.Exit.missing) }
    let opening = "\n\(FileExcerpt.marker)\n"
    if let size = binaries[path] {
      return CommandResult(standardOutput: opening + "\(size)\nbinary\n", standardError: "", exitStatus: 0)
    }
    let content = files[path] ?? ""
    let bytes = Array(content.utf8)
    // Cut by bytes, as `head -c` cuts, and decoded the lossy way the exec channel decodes.
    let shown = String(decoding: bytes.prefix(FileExcerpt.byteLimit), as: UTF8.self)
    // `wc -c` on macOS pads its count with spaces, so the fake does too.
    return CommandResult(
      standardOutput: opening + "     \(bytes.count)\ntext\n" + shown, standardError: "", exitStatus: 0)
  }

  /// Every way a known file can be asked for, and the absolute path each resolves to: by its
  /// absolute path and, under home, as `~/…`.
  private var knownPaths: [(requested: String, resolved: String)] {
    var paths: [(requested: String, resolved: String)] = []
    for path in Set(files.keys).union(binaries.keys).sorted() {
      paths.append((path, path))
      if path.hasPrefix(home + "/") { paths.append(("~/" + path.dropFirst(home.count + 1), path)) }
    }
    return paths
  }
}
#endif
