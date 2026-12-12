import DriverrCore
import Foundation
import Testing

@testable import Driverr

/// The file viewer's read: each state it can end in, through `FakeFileHost` and through
/// runners that fail.
@MainActor
@Suite("File viewer model")
struct FileViewerModelTests {
  private nonisolated static let host = FakeFileHost(
    home: "/home/user",
    files: ["/home/user/app/a.rs": "fn main() {\n    run();\n}\n"],
    binaries: ["/home/user/app/logo.png": 2048]
  )

  /// Whether the runner has a link, changed between reads.
  @MainActor
  private final class Link {
    var isUp = false
  }

  private actor Sent {
    var commands: [String] = []
    func append(_ command: String) { commands.append(command) }
  }

  private static func runner(_ sent: Sent) -> CommandRunner {
    { command in
      await sent.append(command)
      return Self.host.answer(command)
        ?? CommandResult(standardOutput: "", standardError: "", exitStatus: 127)
    }
  }

  private static func request(_ path: String, edit: FileEdit? = nil) -> FileViewRequest {
    FileViewRequest(paneID: "w1:p1", path: path, shownPath: path, edit: edit)
  }

  @Test("a text file loads, once, and its edit is found")
  func loads() async {
    let sent = Sent()
    let edit = FileEdit(filePath: "~/app/a.rs", change: .replacements([.init(old: "go();", new: "run();")]))
    let model = FileViewerModel(
      request: Self.request("~/app/a.rs", edit: edit), hostName: "box", runner: { Self.runner(sent) })

    await model.load()
    await model.load()

    #expect(
      model.state
        == .loaded(FileExcerpt(path: "~/app/a.rs", lines: ["fn main() {", "    run();", "}"], size: 25, isBinary: false)))
    #expect(model.focus == 2...2)
    #expect(model.notice == nil)
    #expect(await sent.commands == [FileExcerpt.command(for: "~/app/a.rs")])
  }

  @Test("an edit that is not in the file says so, and focuses nothing")
  func editNotFound() async {
    let edit = FileEdit(filePath: "/x", change: .replacements([.init(old: "gone", new: "absent")]))
    let model = FileViewerModel(
      request: Self.request("/home/user/app/a.rs", edit: edit), hostName: "box", runner: { Self.runner(Sent()) })
    await model.load()
    #expect(model.focus == nil)
    #expect(model.notice == FileViewerCopy.editNotFound)
  }

  @Test("a link's line is focused, and a line past the end says so and focuses nothing")
  func lineTarget() async {
    func model(_ lines: ClosedRange<Int>) -> FileViewerModel {
      FileViewerModel(
        request: FileViewRequest(
          paneID: "w1:p1", path: "~/app/a.rs", shownPath: "a.rs", edit: nil, lines: lines),
        hostName: "box", runner: { Self.runner(Sent()) })
    }
    let second = model(2...2)
    await second.load()
    #expect(second.focus == 2...2)
    #expect(second.notice == nil)
    #expect(second.isLineTarget)

    let past = model(70...80)
    await past.load()
    #expect(past.focus == nil)
    #expect(past.notice == "Line 70 is past the end of the file.")
  }

  @Test("an edit wins over lines, and is spoken as edited")
  func editWinsOverLines() async {
    let edit = FileEdit(filePath: "~/app/a.rs", change: .replacements([.init(old: "x", new: "}")]))
    let model = FileViewerModel(
      request: FileViewRequest(paneID: "w1:p1", path: "~/app/a.rs", shownPath: "a.rs", edit: edit, lines: 1...1),
      hostName: "box", runner: { Self.runner(Sent()) })
    await model.load()
    #expect(model.focus == 3...3)
    #expect(!model.isLineTarget)
  }

  @Test("a missing file says so")
  func missing() async {
    let model = FileViewerModel(
      request: Self.request("~/nope.rs"), hostName: "box", runner: { Self.runner(Sent()) })
    await model.load()
    #expect(model.state == .failed(.fileUnavailable(path: "~/nope.rs", reason: .missing)))
  }

  @Test("a binary file loads as binary, with no lines")
  func binary() async {
    let binary = FileViewerModel(
      request: Self.request("/home/user/app/logo.png"), hostName: "box", runner: { Self.runner(Sent()) })
    await binary.load()
    #expect(
      binary.state == .loaded(FileExcerpt(path: "/home/user/app/logo.png", lines: [], size: 2048, isBinary: true)))
    #expect(binary.notice == nil)
  }

  @Test("with no link up the viewer says so")
  func notConnected() async {
    let model = FileViewerModel(request: Self.request("/a"), hostName: "box", runner: { nil })
    await model.load()
    #expect(model.state == .failed(.notConnected(host: "box")))
  }

  @Test("a runner's AppError passes through, and any other error reads as unreadable")
  func runnerErrors() async {
    let dropped = FileViewerModel(
      request: Self.request("/a"), hostName: "box",
      runner: { { _ in throw AppError.disconnected(reason: "gone") } })
    await dropped.load()
    #expect(dropped.state == .failed(.disconnected(reason: "gone")))

    struct Odd: Error {}
    let odd = FileViewerModel(request: Self.request("/a"), hostName: "box", runner: { { _ in throw Odd() } })
    await odd.load()
    #expect(odd.state == .failed(.fileUnavailable(path: "/a", reason: .unreadable)))
  }

  @Test("a failed read is read again, and a link that came back is used")
  func retry() async {
    let link = Link()
    let model = FileViewerModel(
      request: Self.request("/home/user/app/a.rs"), hostName: "box",
      runner: { link.isUp ? Self.runner(Sent()) : nil })
    await model.load()
    #expect(model.state == .failed(.notConnected(host: "box")))
    link.isUp = true
    await model.load()
    #expect(model.focus == nil)
    guard case .loaded(let excerpt) = model.state else {
      Issue.record("The second read did not load: \(model.state)")
      return
    }
    #expect(excerpt.lines.count == 3)
  }

  @Test("a read cancelled by closing the sheet records nothing")
  func cancelled() async throws {
    let slow: CommandRunner = { command in
      try await Task.sleep(for: .seconds(30))
      return Self.host.answer(command)!
    }
    let model = FileViewerModel(request: Self.request("/home/user/app/a.rs"), hostName: "box", runner: { slow })
    let read = Task { await model.load() }
    try await Task.sleep(for: .milliseconds(50))
    read.cancel()
    await read.value
    #expect(model.state == .loading)
  }
}
