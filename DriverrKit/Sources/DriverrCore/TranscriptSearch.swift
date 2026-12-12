import Foundation

// MARK: - The query

/// What the reader typed into the transcript search field, made ready for the host.
///
/// **Case folds ASCII only.** The host compares with `awk`'s `tolower` under `LC_ALL=C`, which
/// folds `A` to `Z` and nothing else. The phone uses the same rule (`folded(_:)`), so a hit the
/// host reports is a hit the phone keeps. "Éclair" therefore does not find "éclair".
public struct TranscriptSearchQuery: Hashable, Sendable {
  /// The shortest query that starts a search. Shorter queries match almost every record.
  public static let minimumLength = 3

  /// The query as typed, without whitespace at either end.
  public let text: String

  /// `nil` when the trimmed query is shorter than `minimumLength` characters.
  public init?(_ raw: String) {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.count >= Self.minimumLength else { return nil }
    text = trimmed
  }

  /// The query as the host looks for it: inside a JSON string body, so a quote, a backslash
  /// and a control character are written as their escapes.
  ///
  /// Claude Code (Node) and Codex (serde) write every other character as itself, non-ASCII
  /// included, so the escape set here is theirs: `\"`, `\\`, `\b`, `\f`, `\n`, `\r`, `\t`,
  /// and `\u00XX` in lower-case hex for any other control character.
  public var jsonEscaped: String { Self.jsonEscaped(text) }

  /// Whether `text` holds this query, under the host's case rule.
  public func isFound(in text: String) -> Bool {
    Self.folded(text).contains(Self.folded(self.text))
  }

  /// `text` with `A` to `Z` lowered and every other character kept, the host's `tolower`.
  public static func folded(_ text: String) -> String {
    String(
      String.UnicodeScalarView(
        text.unicodeScalars.map { scalar in
          (0x41...0x5A).contains(scalar.value) ? Unicode.Scalar(scalar.value + 0x20)! : scalar
        }))
  }

  /// See `jsonEscaped`.
  public static func jsonEscaped(_ text: String) -> String {
    var out = ""
    for scalar in text.unicodeScalars {
      switch scalar {
      case "\"": out += "\\\""
      case "\\": out += "\\\\"
      case "\u{08}": out += "\\b"
      case "\u{0C}": out += "\\f"
      case "\n": out += "\\n"
      case "\r": out += "\\r"
      case "\t": out += "\\t"
      default:
        if scalar.value < 0x20 {
          out += String(format: "\\u%04x", scalar.value)
        } else {
          out.unicodeScalars.append(scalar)
        }
      }
    }
    return out
  }
}

// MARK: - One match, as the host reports it

/// The words around a match, cut from one JSON string on the host and decoded here.
public struct TranscriptSearchSnippet: Hashable, Sendable {
  /// The decoded words, with every run of whitespace (newlines included) shown as one space.
  public let text: String
  /// Whether the string goes on before `text`, so the row can show an ellipsis.
  public let isCutBefore: Bool
  /// Whether the string goes on after `text`.
  public let isCutAfter: Bool

  public init(text: String, isCutBefore: Bool, isCutAfter: Bool) {
    self.text = text
    self.isCutBefore = isCutBefore
    self.isCutAfter = isCutAfter
  }

  /// Where the query first occurs in `text`, under the host's case rule, or `nil`.
  ///
  /// The fold changes no character's length, so an offset in the folded text is the same
  /// offset in `text`.
  public func rangeOfMatch(for query: TranscriptSearchQuery) -> Range<String.Index>? {
    let haystack = TranscriptSearchQuery.folded(text)
    let needle = TranscriptSearchQuery.folded(Self.collapsingWhitespace(query.text))
    guard let found = haystack.range(of: needle, options: .literal) else { return nil }
    let lower = haystack.unicodeScalars.distance(
      from: haystack.unicodeScalars.startIndex, to: found.lowerBound)
    let length = haystack.unicodeScalars.distance(from: found.lowerBound, to: found.upperBound)
    let start = text.unicodeScalars.index(text.unicodeScalars.startIndex, offsetBy: lower)
    let end = text.unicodeScalars.index(start, offsetBy: length)
    return start..<end
  }

  /// Every run of whitespace as one space, so a snippet reads as one paragraph.
  static func collapsingWhitespace(_ text: String) -> String {
    text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
  }
}

/// One speech record that holds the query, from one file in one search command.
public struct TranscriptSearchMatch: Hashable, Sendable {
  /// Which of the command's files, in the order they were given.
  public let fileIndex: Int
  /// Claude's top-level `uuid`, or a Codex item's `id`: the record the match is in.
  public let recordID: String
  /// The record's own `timestamp`, or `nil` when it had none the phone could read.
  public let timestamp: Date?
  /// How many speech records the file holds after this one. How far back the match is.
  public let speechRecordsAfter: Int
  public let snippet: TranscriptSearchSnippet

  public init(
    fileIndex: Int, recordID: String, timestamp: Date?, speechRecordsAfter: Int,
    snippet: TranscriptSearchSnippet
  ) {
    self.fileIndex = fileIndex
    self.recordID = recordID
    self.timestamp = timestamp
    self.speechRecordsAfter = speechRecordsAfter
    self.snippet = snippet
  }
}

/// What one search command printed, read back.
///
/// The wire format is `TranscriptCommands.searchCommand`'s, in `DriverrTranscript`:
///
/// ```
/// !0<TAB>looked
/// 0<TAB><record id><TAB><timestamp><TAB><records after><TAB><0|1><TAB><0|1><TAB><snippet>
/// !1<TAB>missing
/// ```
///
/// A marker line per file says the host looked at it, or found it gone. A match line opens
/// with its file's index. The two flags say whether the snippet was cut before and after.
/// The snippet is still JSON-escaped, and JSON escapes every tab and newline, so it is safe
/// as the last field.
public struct TranscriptSearchAnswer: Hashable, Sendable {
  /// The files the host looked at.
  public var looked: Set<Int> = []
  /// The files the host found gone.
  public var missing: Set<Int> = []
  /// In the order the host printed them: file by file, oldest first within a file.
  public var matches: [TranscriptSearchMatch] = []

  public init(looked: Set<Int> = [], missing: Set<Int> = [], matches: [TranscriptSearchMatch] = []) {
    self.looked = looked
    self.missing = missing
    self.matches = matches
  }

  /// What opens a marker line. A match line opens with a digit.
  public static let markerMark = "!"
  public static let lookedWord = "looked"
  public static let missingWord = "missing"

  /// Reads a search command's output.
  ///
  /// - A line in neither shape is dropped, so a shell diagnostic is never a match.
  /// - A match whose decoded snippet does not hold the query is dropped. The host matches
  ///   inside the escaped text, so `\n` can match a query that starts with `n`.
  public static func parse(_ output: String, query: TranscriptSearchQuery) -> TranscriptSearchAnswer {
    var answer = TranscriptSearchAnswer()
    for line in output.split(separator: "\n", omittingEmptySubsequences: true) {
      if line.hasPrefix(markerMark) {
        let fields = line.dropFirst(markerMark.count).split(
          separator: "\t", omittingEmptySubsequences: false)
        guard fields.count == 2, let index = Int(fields[0]), index >= 0 else { continue }
        switch fields[1] {
        case Substring(lookedWord): answer.looked.insert(index)
        case Substring(missingWord): answer.missing.insert(index)
        default: continue
        }
        continue
      }
      let fields = line.split(separator: "\t", maxSplits: 6, omittingEmptySubsequences: false)
      guard fields.count == 7,
        let index = Int(fields[0]), index >= 0,
        let after = Int(fields[3]), after >= 0
      else { continue }
      let recordID = String(fields[1])
      guard !recordID.isEmpty, recordID != "?" else { continue }
      let isCutBefore = fields[4] == "1"
      let isCutAfter = fields[5] == "1"
      let decoded = decodedSnippet(String(fields[6]), isCutBefore: isCutBefore, isCutAfter: isCutAfter)
      guard query.isFound(in: decoded) else { continue }
      let text = TranscriptSearchSnippet.collapsingWhitespace(decoded)
      guard !text.isEmpty else { continue }
      answer.matches.append(
        TranscriptSearchMatch(
          fileIndex: index,
          recordID: recordID,
          timestamp: timestamp(String(fields[2])),
          speechRecordsAfter: after,
          snippet: TranscriptSearchSnippet(
            text: text, isCutBefore: isCutBefore, isCutAfter: isCutAfter)
        ))
    }
    return answer
  }

  /// A JSON string body, possibly cut at either end, decoded.
  ///
  /// The host cuts on byte offsets. It keeps the cut off an escape sequence, but not off a
  /// UTF-8 sequence, and the bytes became a `String` with each broken sequence replaced by
  /// U+FFFD. So at a cut edge:
  ///
  /// - a replacement character is trimmed,
  /// - an escape with too few characters left is dropped,
  /// - a surrogate without its pair is dropped.
  ///
  /// None of these is ever shown as U+FFFD. A malformed escape inside the text is dropped too.
  public static func decodedSnippet(_ body: String, isCutBefore: Bool, isCutAfter: Bool) -> String {
    var scalars = Array(body.unicodeScalars)
    if isCutBefore { while scalars.first == "\u{FFFD}" { scalars.removeFirst() } }
    if isCutAfter { while scalars.last == "\u{FFFD}" { scalars.removeLast() } }

    var out = String.UnicodeScalarView()
    var index = 0
    /// A high surrogate waiting for its low half.
    var pendingHigh: UInt32?

    func hex(at start: Int) -> UInt32? {
      guard start + 4 <= scalars.count else { return nil }
      var value: UInt32 = 0
      for scalar in scalars[start..<start + 4] {
        guard scalar.isASCII, let digit = Int(String(scalar), radix: 16) else { return nil }
        value = value * 16 + UInt32(digit)
      }
      return value
    }

    scan: while index < scalars.count {
      let scalar = scalars[index]
      guard scalar == "\\" else {
        pendingHigh = nil
        out.append(scalar)
        index += 1
        continue
      }
      guard index + 1 < scalars.count else { break }
      let kind = scalars[index + 1]
      index += 2
      switch kind {
      case "\"": out.append("\""); pendingHigh = nil
      case "\\": out.append("\\"); pendingHigh = nil
      case "/": out.append("/"); pendingHigh = nil
      case "b": out.append("\u{08}"); pendingHigh = nil
      case "f": out.append("\u{0C}"); pendingHigh = nil
      case "n": out.append("\n"); pendingHigh = nil
      case "r": out.append("\r"); pendingHigh = nil
      case "t": out.append("\t"); pendingHigh = nil
      case "u":
        // Too few characters left is an escape the cut split, and ends the text.
        guard index + 4 <= scalars.count else { break scan }
        guard let value = hex(at: index) else {
          // Not hex: a broken escape. Only `\u` is dropped.
          pendingHigh = nil
          continue
        }
        index += 4
        switch value {
        case 0xD800...0xDBFF:
          pendingHigh = value
        case 0xDC00...0xDFFF:
          if let high = pendingHigh,
            let joined = Unicode.Scalar(0x10000 + ((high - 0xD800) << 10) + (value - 0xDC00))
          {
            out.append(joined)
          }
          pendingHigh = nil
        default:
          pendingHigh = nil
          if let decoded = Unicode.Scalar(value) { out.append(decoded) }
        }
      default:
        // Not an escape JSON has. Dropped with its backslash.
        pendingHigh = nil
      }
    }
    return String(out)
  }

  /// An ISO 8601 time with or without fractional seconds, as both agents write them.
  static func timestamp(_ value: String) -> Date? {
    guard !value.isEmpty, value != "?" else { return nil }
    if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(value) {
      return date
    }
    return try? Date.ISO8601FormatStyle().parse(value)
  }
}

// MARK: - The results

/// One match, placed on the pane it belongs to.
public struct TranscriptSearchHit: Identifiable, Hashable, Sendable {
  public let hostID: Host.ID
  public let hostName: String
  public let paneID: String
  /// The pane's title, as the pane switcher shows it.
  public let paneTitle: String
  /// Where the pane is: its working directory, and the machine when a core added it.
  public let location: String
  public let match: TranscriptSearchMatch

  /// Two hosts can serve the same tree, and two panes can read one file, so the id carries
  /// all three.
  public var id: String { "\(hostID.uuidString)|\(paneID)|\(match.recordID)" }

  public init(
    hostID: Host.ID, hostName: String, paneID: String, paneTitle: String, location: String,
    match: TranscriptSearchMatch
  ) {
    self.hostID = hostID
    self.hostName = hostName
    self.paneID = paneID
    self.paneTitle = paneTitle
    self.location = location
    self.match = match
  }
}

/// A host, or a machine a core added, whose search failed. Named as its own row, so a host
/// with no hits and a host that never answered do not look the same.
public struct TranscriptSearchFailure: Identifiable, Hashable, Sendable {
  public let hostID: Host.ID
  /// The machine a core added, or `nil` for the host itself.
  public let machine: String?
  /// What the row calls it: the host's name, or "<machine> on <host>".
  public let name: String
  /// `AppError`'s words.
  public let reason: String

  public var id: String { "\(hostID.uuidString)|\(machine ?? "")" }

  public init(hostID: Host.ID, hostName: String, machine: String?, reason: String) {
    self.hostID = hostID
    self.machine = machine
    self.name = machine.map { "\($0) on \(hostName)" } ?? hostName
    self.reason = reason
  }
}

/// Everything one search found, ready to draw.
public struct TranscriptSearchResults: Hashable, Sendable {
  /// Newest first. See `merged(_:)`.
  public let hits: [TranscriptSearchHit]
  public let failures: [TranscriptSearchFailure]
  /// Agent panes whose file could not be told: none found, or several candidates.
  public let skippedPanes: Int
  /// Saved hosts with no connection, which the search did not reach.
  public let unconnectedHosts: Int

  public init(
    hits: [TranscriptSearchHit], failures: [TranscriptSearchFailure], skippedPanes: Int,
    unconnectedHosts: Int
  ) {
    self.hits = Self.merged(hits)
    self.failures = failures
    self.skippedPanes = skippedPanes
    self.unconnectedHosts = unconnectedHosts
  }

  /// Newest first across every host, by the record's own time. A hit with no time goes
  /// last, in the order it was given. The sort is stable, so equal times keep that order too.
  public static func merged(_ hits: [TranscriptSearchHit]) -> [TranscriptSearchHit] {
    hits.enumerated().sorted { left, right in
      switch (left.element.match.timestamp, right.element.match.timestamp) {
      case (let l?, let r?):
        return l != r ? l > r : left.offset < right.offset
      case (.some, nil): return true
      case (nil, .some): return false
      case (nil, nil): return left.offset < right.offset
      }
    }.map(\.element)
  }

  /// Whether there is nothing to list: no hit and no failed host.
  public var isEmpty: Bool { hits.isEmpty && failures.isEmpty }

  /// The line under the results that names what the search did not cover, or `nil`.
  public var footer: String? {
    TranscriptSearchCopy.footer(skippedPanes: skippedPanes, unconnectedHosts: unconnectedHosts)
  }
}

/// The search's words, here so `swift test` covers them.
public enum TranscriptSearchCopy {
  public static let prompt = "Search Transcripts"
  public static let searching = "Searching…"
  public static let tooShort =
    "Type at least \(TranscriptSearchQuery.minimumLength) characters, then search."

  /// "2 panes not searched. 1 host not connected." or `nil` when the search covered
  /// everything.
  public static func footer(skippedPanes: Int, unconnectedHosts: Int) -> String? {
    var parts: [String] = []
    if skippedPanes > 0 {
      parts.append("\(skippedPanes) \(skippedPanes == 1 ? "pane" : "panes") not searched.")
    }
    if unconnectedHosts > 0 {
      parts.append(
        "\(unconnectedHosts) \(unconnectedHosts == 1 ? "host" : "hosts") not connected.")
    }
    return parts.isEmpty ? nil : parts.joined(separator: " ")
  }

  /// The failed row's title.
  public static func failed(_ failure: TranscriptSearchFailure) -> String {
    "Could not search \(failure.name)"
  }
}
