import Foundation

/// A file an agent's message names, made into a link the chat draws and the file viewer opens.
///
/// **Only a whole inline-code span is read, never prose.** Prose holds too many things shaped
/// like paths (`and/or`, `TCP/IP`, dates, bare domains), and agents put the paths they mean in
/// code. `detect(inCode:)` decides the shape. A markdown link whose target is a path on the
/// host (`[the pool](src/pool.rs#L70)`) is read by `fromMarkdownTarget(_:)`.
///
/// **The path is kept as written, never resolved.** A turn's render is reused for as long as
/// its text is unchanged (`TranscriptRender`), and the pane's directory can change under it.
/// The tap resolves it with `FileReference.resolve(path:paneDirectory:)`.
public struct FileLink: Hashable, Sendable {
  /// The link's own URL scheme. Not `driverr`, the registered scheme, so no link in a message
  /// can reach a route that the app answers from outside.
  public static let scheme = "x-driverr-file"

  /// The path as the message wrote it: absolute, `~/…`, or relative to the agent's folder.
  public let path: String
  /// The lines to scroll to and mark, numbered from 1, or `nil` to open at the top.
  public let lines: ClosedRange<Int>?

  public init(path: String, lines: ClosedRange<Int>? = nil) {
    self.path = path
    self.lines = lines
  }

  // MARK: The URL a link attribute carries

  /// `x-driverr-file:open?path=<path>&line=70&end=80`, with every character of the path but
  /// letters, digits and `-._~/` percent-encoded, so `&`, `=`, `?` and `#` in a name survive.
  public var url: URL {
    var components = URLComponents()
    components.scheme = Self.scheme
    components.path = Self.action
    var items = [URLQueryItem(name: "path", value: Self.encoded(path))]
    if let lines {
      items.append(URLQueryItem(name: "line", value: String(lines.lowerBound)))
      if lines.upperBound > lines.lowerBound {
        items.append(URLQueryItem(name: "end", value: String(lines.upperBound)))
      }
    }
    components.percentEncodedQueryItems = items
    // Every part is set from known-good characters, so the URL always forms.
    return components.url ?? URL(string: "\(Self.scheme):\(Self.action)")!
  }

  /// The link a URL from `url` carries. `nil` for any other scheme, another action or no path.
  public init?(url: URL) {
    guard url.scheme?.lowercased() == Self.scheme,
      let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
      components.path == Self.action,
      let items = components.queryItems,
      let path = items.first(where: { $0.name == "path" })?.value, !path.isEmpty
    else { return nil }
    let line = items.first { $0.name == "line" }?.value.flatMap { Int($0) }
    let end = items.first { $0.name == "end" }?.value.flatMap { Int($0) }
    self.init(path: path, lines: Self.lines(start: line, end: end))
  }

  private static let action = "open"

  private static let unreserved: CharacterSet = {
    var set = CharacterSet(charactersIn: "-._~/")
    set.formUnion(CharacterSet(charactersIn: "a"..."z"))
    set.formUnion(CharacterSet(charactersIn: "A"..."Z"))
    set.formUnion(CharacterSet(charactersIn: "0"..."9"))
    return set
  }()

  private static func encoded(_ text: String) -> String {
    text.addingPercentEncoding(withAllowedCharacters: unreserved) ?? text
  }

  /// A start below 1 opens at the top. An end before the start is the start alone.
  private static func lines(start: Int?, end: Int?) -> ClosedRange<Int>? {
    guard let start, start >= 1 else { return nil }
    guard let end, end > start else { return start...start }
    return start...end
  }

  // MARK: Reading a code span

  /// The link an inline-code span is, or `nil` when the span is not shaped like a path.
  ///
  /// - The span is trimmed, then loses trailing `.` `,` `;` `:` `!` `?` `)`, repeatedly, and a
  ///   leading `(` when a `)` went. A path whose parentheses do not pair is not a path, so
  ///   `foo/bar.baz()` is out and `app/(auth)/page.tsx` is in.
  /// - A suffix `:N`, `:N:C` (the column is dropped) or `:N-M` gives the lines. `:0` opens at
  ///   the top. Any other colon means the span is not a path.
  /// - Never a path: whitespace, a URL or `scheme:`, a leading `-` or `@`, a shell or glob
  ///   character, `#`, a trailing `/` (a folder), `/` or `~` alone, `~user`.
  /// - A `~/…` path needs nothing more: `~/.zshrc`. An absolute path needs a second `/` or an
  ///   extension, so a slash command (`/help`) is not a link. A route (`/api/users`) still is.
  /// - A relative path needs a `/` and a last part that is a dotfile or ends in an extension
  ///   that starts with a letter. That keeps out member names (`model.load`), versions
  ///   (`v1.2`) and branches (`origin/main`). A bare `README.md` is not a link.
  public static func detect(inCode code: String) -> FileLink? {
    var text = Substring(code.trimmingCharacters(in: .whitespacesAndNewlines))
    var closed = 0
    while let last = text.last, ".,;:!?)".contains(last) {
      if last == ")" { closed += 1 }
      text.removeLast()
    }
    if closed > 0, text.hasPrefix("(") { text.removeFirst() }
    guard !text.isEmpty, parenthesesPair(text),
      !text.contains(where: { $0.isWhitespace || forbidden.contains($0) }),
      !text.hasPrefix("-"), !text.hasPrefix("@")
    else { return nil }

    let (path, lines) = splitLineSuffix(text)
    guard let path, !path.contains(":"), isPathShaped(path) else { return nil }
    return FileLink(path: String(path), lines: lines)
  }

  private static let forbidden = Set("*?[]{}<>|;$`\"'\\#")

  /// Whether every `(` in `text` closes, in order.
  private static func parenthesesPair(_ text: Substring) -> Bool {
    var depth = 0
    for character in text {
      if character == "(" { depth += 1 }
      if character == ")" { depth -= 1 }
      if depth < 0 { return false }
    }
    return depth == 0
  }

  /// `text` less a trailing `:N`, `:N:C` or `:N-M`, and the lines it named. The path is `nil`
  /// when a suffix is malformed.
  private static func splitLineSuffix(_ text: Substring) -> (Substring?, ClosedRange<Int>?) {
    let parts = text.split(separator: ":", omittingEmptySubsequences: false)
    guard parts.count > 1 else { return (text, nil) }
    func number(_ part: Substring) -> Int? {
      guard !part.isEmpty, part.allSatisfy(\.isASCII), part.allSatisfy(\.isNumber) else { return nil }
      return Int(part)
    }
    // `:N:C`.
    if parts.count >= 3, let line = number(parts[parts.count - 2]), number(parts[parts.count - 1]) != nil {
      let path = text[..<parts[parts.count - 2].startIndex].dropLast()
      return (path, Self.lines(start: line, end: nil))
    }
    let last = parts[parts.count - 1]
    let path = text[..<last.startIndex].dropLast()
    // `:N-M`.
    let range = last.split(separator: "-", omittingEmptySubsequences: false)
    if range.count == 2, let start = number(range[0]), let end = number(range[1]) {
      return (path, Self.lines(start: start, end: end))
    }
    // `:N`.
    if let line = number(last) { return (path, Self.lines(start: line, end: nil)) }
    return (nil, nil)
  }

  private static func isPathShaped(_ path: Substring) -> Bool {
    guard !path.hasSuffix("/"), path != "/", path != "~" else { return false }
    if path.hasPrefix("~/") { return true }
    if path.hasPrefix("/") {
      return path.dropFirst().contains("/") || hasExtension(path.split(separator: "/").last ?? "")
    }
    // A scheme (`file:`) has already failed on its colon, and `~user` fails here.
    guard !path.hasPrefix("~"), path.contains("/"), let name = path.split(separator: "/").last
    else { return false }
    if name.hasPrefix(".") {
      // A dotfile, not `.` or `..`.
      return name.dropFirst().contains { $0 != "." }
    }
    return hasExtension(name)
  }

  /// Whether a file name ends in an extension that starts with a letter: `pool.rs`, not `v1.2`.
  private static func hasExtension(_ name: Substring) -> Bool {
    guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return false }
    return name[name.index(after: dot)...].first?.isLetter == true
  }

  // MARK: Reading a markdown link

  /// The link a markdown link's target is when it names a path on the host: no scheme, no
  /// host, a path. A `#L70` or `#L70-L80` fragment gives the lines. Without one, a `:70`,
  /// `:70:5` or `:70-80` suffix on the path does, as in a code span. Any other fragment opens
  /// at the top.
  public static func fromMarkdownTarget(_ url: URL) -> FileLink? {
    guard url.scheme == nil,
      let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
      components.host == nil
    else { return nil }
    let path = components.path
    guard !path.isEmpty, !path.hasPrefix("//") else { return nil }
    if let lines = components.fragment.flatMap(lines(fromFragment:)) {
      return FileLink(path: path, lines: lines)
    }
    let (stripped, lines) = splitLineSuffix(Substring(path))
    guard let stripped, !stripped.isEmpty else { return FileLink(path: path) }
    return FileLink(path: String(stripped), lines: lines)
  }

  /// The path with each leading `./` dropped, so `./src/a.rs` and `src/a.rs` are one file.
  public var normalizedPath: String {
    var path = Substring(self.path)
    while path.hasPrefix("./") { path = path.dropFirst(2) }
    return String(path)
  }

  /// `L70` or `L70-L80`, as GitHub writes a line anchor.
  private static func lines(fromFragment fragment: String) -> ClosedRange<Int>? {
    let parts = fragment.split(separator: "-", omittingEmptySubsequences: false)
    guard (1...2).contains(parts.count),
      parts.allSatisfy({ $0.hasPrefix("L") && $0.count > 1 && $0.dropFirst().allSatisfy(\.isASCII) })
    else { return nil }
    let numbers = parts.map { Int($0.dropFirst()) }
    guard let start = numbers[0] else { return nil }
    return lines(start: start, end: numbers.count == 2 ? numbers[1] : nil)
  }
}
