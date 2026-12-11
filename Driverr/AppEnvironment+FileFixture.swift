#if DEBUG
import DriverrCore
import Foundation

// MARK: - The file viewer's files

extension AppEnvironment {
  /// `-uiTestingSlowFileRead`: every file read takes 900 ms, so a capture or a test sees the
  /// viewer open before its lines arrive, as on a real link.
  static var isFileReadSlow: Bool {
    ProcessInfo.processInfo.arguments.contains("-uiTestingSlowFileRead")
  }

  /// `-uiTestingFileProblems`: `pool.rs` is binary and `config.rs` is missing, so a capture can
  /// show both states from the edit fixture's cards.
  static var hasFileProblems: Bool {
    ProcessInfo.processInfo.arguments.contains("-uiTestingFileProblems")
  }

  /// The files `editTranscript`'s calls name, under the pane's directory `~/dev/driverr`.
  ///
  /// `pool.rs` holds the async `acquire` the finished `Edit` wrote, near line 70. `config.rs`
  /// is larger than `FileExcerpt.byteLimit`, with the `MultiEdit`'s first change near the top.
  /// `docs/index.md` still holds the line the pending `Edit` has not changed yet.
  static let fileFixture = FakeFileHost(
    home: "/Users/dev",
    files: hasFileProblems
      ? ["/Users/dev/dev/driverr/README.md": poolReadme]
      : [
        "/Users/dev/dev/driverr/src/pool.rs": poolSource,
        "/Users/dev/dev/driverr/src/config.rs": configSource,
        "/Users/dev/dev/driverr/README.md": poolReadme,
        "/Users/dev/dev/driverr/docs/index.md": docsIndex,
      ],
    binaries: hasFileProblems ? ["/Users/dev/dev/driverr/src/pool.rs": 48_213] : [:],
    delay: isFileReadSlow ? .milliseconds(900) : .zero
  )

  /// About 120 lines of Rust, with the edited `acquire` at line 70.
  private static let poolSource: String = {
    var lines = [
      "//! A bounded pool of connections to one host.",
      "",
      "use std::collections::VecDeque;",
      "use std::sync::Mutex;",
      "use std::time::Duration;",
      "",
      "use crate::config::Config;",
      "use crate::connection::Connection;",
      "",
      "/// Hands out connections, at most `capacity` at once.",
      "pub struct Pool {",
      "    idle: Mutex<VecDeque<Connection>>,",
      "    capacity: usize,",
      "    timeout: Duration,",
      "}",
      "",
      "impl Pool {",
      "    pub fn new(config: &Config) -> Self {",
      "        Pool {",
      "            idle: Mutex::new(VecDeque::with_capacity(config.capacity)),",
      "            capacity: config.capacity,",
      "            timeout: config.timeout,",
      "        }",
      "    }",
      "",
    ]
    // Helpers, so the edit sits well down the file.
    for index in 1...10 {
      lines += [
        "    /// Step \(index) of the slot bookkeeping. The guard is dropped before every await.",
        "    fn step_\(index)(&self) -> usize {",
        "        self.idle.lock().unwrap().len() + \(index)",
        "    }",
      ]
    }
    lines += [
      "",
      "    /// Waits for a free slot, then takes the oldest idle connection.",
      "",
      "    pub async fn acquire(&self) -> Connection {",
      "        self.wait_for_slot().await",
      "    }",
      "",
    ]
    for index in 1...12 {
      lines += [
        "    /// Returns connection \(index) to the idle list once it is healthy again.",
        "    fn release_\(index)(&self, connection: Connection) {",
        "        self.idle.lock().unwrap().push_back(connection);",
        "    }",
      ]
    }
    lines.append("}")
    return lines.joined(separator: "\n") + "\n"
  }()

  /// More than `FileExcerpt.byteLimit`, so the viewer shows its start and says so.
  private static let configSource: String = {
    var lines = [
      "//! The pool's settings.",
      "",
      "const CAPACITY: usize = 32;",
      "",
      "pub struct Config {",
      "    pub capacity: usize,",
      "    pub timeout: Duration,",
      "    pub retries: u32,",
      "}",
      "",
    ]
    var bytes = lines.joined(separator: "\n").utf8.count
    var index = 1
    while bytes < FileExcerpt.byteLimit + 40_000 {
      let line = "const LIMIT_\(index): usize = \(index * 64); // a generated table entry"
      lines.append(line)
      bytes += line.utf8.count + 1
      index += 1
    }
    return lines.joined(separator: "\n") + "\n"
  }()

  /// The docs index before the pending edit adds the README to it.
  private static let docsIndex = """
    # Docs

    * [Pool](pool.md)
    * [Config](config.md)

    """
}
#endif
