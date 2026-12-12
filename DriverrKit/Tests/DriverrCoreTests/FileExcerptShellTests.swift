import Foundation
import Testing

@testable import DriverrCore

/// `FileExcerpt.command(for:)` run by a real `/bin/sh` on this Mac, as an exec channel runs it:
/// `-c`, no terminal, and a UTF-8 locale, which a login shell's rc file often sets.
///
/// A fake answers what its author thought the script prints. Only a real shell shows what
/// `tr`, `head` and `wc` do with real bytes: under a UTF-8 locale BSD `tr` stops at the first
/// byte that is not UTF-8, so a binary file once read as text.
@Suite("FileExcerpt under a real shell")
struct FileExcerptShellTests {
  /// Runs `command` under `/bin/sh -c` with `home` as `$HOME` and a UTF-8 locale. A dispatch
  /// thread blocks here, never a cooperative one, which Swift Testing's pool cannot spare.
  private static func runner(home: URL) -> CommandRunner {
    { command in
      try await withCheckedThrowingContinuation { continuation in
        DispatchQueue.global().async {
          let process = Process()
          process.executableURL = URL(fileURLWithPath: "/bin/sh")
          process.arguments = ["-c", command]
          process.environment = [
            "HOME": home.path,
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
            "LANG": "en_US.UTF-8",
            "LC_ALL": "en_US.UTF-8",
          ]
          let out = Pipe()
          let err = Pipe()
          process.standardOutput = out
          process.standardError = err
          process.standardInput = FileHandle.nullDevice
          do {
            try process.run()
            // Read before waiting: a full pipe buffer deadlocks the child.
            let outData = out.fileHandleForReading.readDataToEndOfFile()
            let errData = err.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            continuation.resume(
              returning: CommandResult(
                standardOutput: String(decoding: outData, as: UTF8.self),
                standardError: String(decoding: errData, as: UTF8.self),
                exitStatus: Int(process.terminationStatus)))
          } catch {
            continuation.resume(throwing: error)
          }
        }
      }
    }
  }

  private static func scratch() throws -> URL {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("driverr-file-excerpt-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }

  @Test("a file whose bytes are not UTF-8 before its first NUL reads as binary")
  func binary() async throws {
    let home = try Self.scratch()
    defer { try? FileManager.default.removeItem(at: home) }
    // A Mach-O header: 0xCF is not UTF-8, and the NUL comes after it.
    var bytes: [UInt8] = [0xCF, 0xFA, 0xED, 0xFE, 0x07, 0x00, 0x00, 0x01]
    bytes += Array(repeating: 0x41, count: 100)
    try Data(bytes).write(to: home.appendingPathComponent("tool"))

    let excerpt = try await FileExcerpt.read("~/tool", run: Self.runner(home: home))
    #expect(excerpt.isBinary)
    #expect(excerpt.size == bytes.count)
    #expect(excerpt.lines.isEmpty)
  }

  @Test("a UTF-8 text file in a folder with a space reads back line by line")
  func text() async throws {
    let home = try Self.scratch()
    defer { try? FileManager.default.removeItem(at: home) }
    let folder = home.appendingPathComponent("my app")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let text = "fn main() {\n    println!(\"café\");\n}\n"
    try text.write(to: folder.appendingPathComponent("it's.rs"), atomically: true, encoding: .utf8)

    let excerpt = try await FileExcerpt.read(folder.path + "/it's.rs", run: Self.runner(home: home))
    #expect(!excerpt.isBinary)
    #expect(excerpt.lines == ["fn main() {", "    println!(\"café\");", "}"])
    #expect(excerpt.size == text.utf8.count)
  }

  @Test("a missing path and a folder exit with their own reasons")
  func reasons() async throws {
    let home = try Self.scratch()
    defer { try? FileManager.default.removeItem(at: home) }
    let run = Self.runner(home: home)
    await #expect(throws: AppError.fileUnavailable(path: "~/nope", reason: .missing)) {
      try await FileExcerpt.read("~/nope", run: run)
    }
    await #expect(throws: AppError.fileUnavailable(path: home.path, reason: .folder)) {
      try await FileExcerpt.read(home.path, run: run)
    }
  }
}
