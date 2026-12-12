import Foundation

/// A file an agent's message names, made into a link the chat can draw and the viewer can
/// open. STUB for the red-first run.
public struct FileLink: Hashable, Sendable {
  public static let scheme = "x-driverr-file"

  public let path: String
  public let lines: ClosedRange<Int>?

  public init(path: String, lines: ClosedRange<Int>? = nil) {
    self.path = path
    self.lines = lines
  }

  public var url: URL { URL(string: "\(Self.scheme):open")! }

  public init?(url: URL) { nil }

  public static func detect(inCode code: String) -> FileLink? { nil }

  public static func fromMarkdownTarget(_ url: URL) -> FileLink? { nil }
}
