import Foundation

/// The port field of the port preview: what it starts with, and what it accepts.
public enum PortEntry {
  /// The port the field shows before anything was opened. Many dev servers use it.
  public static let defaultPort = 3000

  /// The port in `text`, or `nil` when `text` is not one.
  ///
  /// Digits only, with spaces at either end ignored. Port 0 and anything above 65535 are not
  /// ports a server can listen on.
  public static func port(from text: String) -> Int? {
    let trimmed = text.trimmingCharacters(in: .whitespaces)
    guard !trimmed.isEmpty, trimmed.count <= 5, trimmed.allSatisfy(\.isASCIIDigit),
      let port = Int(trimmed), (1...65535).contains(port)
    else { return nil }
    return port
  }
}

extension Character {
  fileprivate var isASCIIDigit: Bool { isASCII && isWholeNumber }
}
