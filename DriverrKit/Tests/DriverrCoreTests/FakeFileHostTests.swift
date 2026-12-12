import Foundation
import Testing

@testable import DriverrCore

@Suite("FakeFileHost")
struct FakeFileHostTests {
  private static let host = FakeFileHost(
    home: "/Users/dev",
    files: ["/Users/dev/src/a.rs": "one\ntwo\n", "/srv/b.txt": "b\n"],
    binaries: ["/Users/dev/logo.png": 2048]
  )

  @Test("a known file reads back by its absolute path and its home path")
  func known() throws {
    for path in ["/Users/dev/src/a.rs", "~/src/a.rs"] {
      let excerpt = try FileExcerpt.parse(
        try #require(Self.host.answer(FileExcerpt.command(for: path))), path: path)
      #expect(excerpt.lines == ["one", "two"])
      #expect(excerpt.size == 8)
    }
  }

  @Test("a binary file reads back as binary")
  func binary() throws {
    let excerpt = try FileExcerpt.parse(
      try #require(Self.host.answer(FileExcerpt.command(for: "~/logo.png"))), path: "~/logo.png")
    #expect(excerpt.isBinary)
    #expect(excerpt.size == 2048)
  }

  @Test("an unknown path is missing")
  func unknown() throws {
    let result = try #require(Self.host.answer(FileExcerpt.command(for: "/nope")))
    #expect(throws: AppError.fileUnavailable(path: "/nope", reason: .missing)) {
      try FileExcerpt.parse(result, path: "/nope")
    }
  }

  @Test("a file over the limit is cut at the limit")
  func cut() throws {
    let big = String(repeating: "0123456789abcde\n", count: 20_000)
    let host = FakeFileHost(home: "/h", files: ["/h/big": big])
    let excerpt = try FileExcerpt.parse(try #require(host.answer(FileExcerpt.command(for: "/h/big"))), path: "/h/big")
    #expect(excerpt.isTruncated)
    #expect(excerpt.lines.count == FileExcerpt.byteLimit / 16)
  }

  @Test("a command that is not a read is not answered")
  func notARead() async throws {
    #expect(Self.host.answer("uname -a") == nil)
    #expect(Self.host.answer(DirectoryListing.command(for: "/srv")) == nil)
    #expect(try await Self.host.run("uname -a") == nil)
  }
}
