/// Screens in the form herdr's `pane read --source visible --format ansi` returns, from
/// herdr 0.8.2 (protocol 20) and Claude Code v2.1.241. The escapes, the column widths and the
/// row layout are a capture's. Claude Code's own interface text is kept as captured: the
/// banner, the tips, the release-note line, the spinner lines, the status bar words, and
/// notices such as the update, MCP, model, rename and remote-control lines. The effort level,
/// the plan name and the MCP server count in that text are edited. Every name, path, address
/// and sentence a person or a session wrote is invented for the fixture, and each fills the
/// span it sits in. Edit text in place and keep its length, or the rows stop lining up.
///
/// One source line per terminal row, joined with `\n`. Escapes are byte-exact: `\u{1B}`
/// opens every SGR sequence, and `\u{A0}` is the no-break space Claude Code puts after the
/// composer's caret and never after a sent one. Do not tidy either.
enum PaneScreenFixture {

  /// A mid-conversation pane: an assistant message at row 37, a tool call at 42 with the same
  /// glyph, and an empty composer at 54.
  static let claudeCodeAssistantMessage = [
    "\u{1B}[0m\u{1B}[48;5;8m  \u{1B}[0m\u{1B}[38;5;15m\u{1B}[48;5;8mfor the west pier – the guide \u{1B}[0m\u{1B}[48;5;8m     \u{1B}[0m",
    "\u{1B}[0m\u{1B}[48;5;8m  \u{1B}[0m\u{1B}[38;5;15m\u{1B}[48;5;8masks each new harbour row to show \u{1B}[0m\u{1B}[48;5;8m \u{1B}[0m",
    "\u{1B}[0m\u{1B}[48;5;8m  \u{1B}[0m\u{1B}[38;5;15m\u{1B}[48;5;8mwhere it reads its \u{1B}[0m\u{1B}[38;5;12m\u{1B}[48;5;8mtide_gauge\u{1B}[0m\u{1B}[38;5;15m\u{1B}[48;5;8m from,\u{1B}[0m\u{1B}[48;5;8m \u{1B}[0m",
    "\u{1B}[0m\u{1B}[48;5;8m  \u{1B}[0m\u{1B}[38;5;15m\u{1B}[48;5;8mand that check is the main reason\u{1B}[0m\u{1B}[48;5;8m  \u{1B}[0m",
    "\u{1B}[0m\u{1B}[48;5;8m  \u{1B}[0m\u{1B}[38;5;15m\u{1B}[48;5;8mthe printed sheets still \u{1B}[0m\u{1B}[48;5;8m          \u{1B}[0m",
    "\u{1B}[0m\u{1B}[48;5;8m  \u{1B}[0m\u{1B}[38;5;15m\u{1B}[48;5;8mhave no gaps. If the plain answer\u{1B}[0m\u{1B}[48;5;8m  \u{1B}[0m",
    "\u{1B}[0m\u{1B}[48;5;8m  \u{1B}[0m\u{1B}[38;5;15m\u{1B}[48;5;8mis 'this needs a second gauge', go\u{1B}[0m\u{1B}[48;5;8m \u{1B}[0m",
    "\u{1B}[0m\u{1B}[48;5;8m  \u{1B}[0m\u{1B}[38;5;15m\u{1B}[48;5;8mahead, say why in the note and \u{1B}[0m\u{1B}[48;5;8m    \u{1B}[0m",
    "\u{1B}[0m\u{1B}[48;5;8m  \u{1B}[0m\u{1B}[38;5;15m\u{1B}[48;5;8madd one. If part can use an old \u{1B}[0m\u{1B}[48;5;8m   \u{1B}[0m",
    "\u{1B}[0m\u{1B}[48;5;8m  \u{1B}[0m\u{1B}[38;5;15m\u{1B}[48;5;8mgauge (which hour the flood tide \u{1B}[0m\u{1B}[48;5;8m  \u{1B}[0m",
    "\u{1B}[0m\u{1B}[48;5;8m  \u{1B}[0m\u{1B}[38;5;15m\u{1B}[48;5;8mturns in, for one), split it up \u{1B}[0m\u{1B}[48;5;8m   \u{1B}[0m",
    "\u{1B}[0m\u{1B}[48;5;8m  \u{1B}[0m\u{1B}[38;5;15m\u{1B}[48;5;8mthat way. Do not build a new gauge\u{1B}[0m\u{1B}[48;5;8m \u{1B}[0m",
    "\u{1B}[0m\u{1B}[48;5;8m  \u{1B}[0m\u{1B}[38;5;15m\u{1B}[48;5;8mby habit, and do not drop a port \u{1B}[0m\u{1B}[48;5;8m  \u{1B}[0m",
    "\u{1B}[0m\u{1B}[48;5;8m  \u{1B}[0m\u{1B}[38;5;15m\u{1B}[48;5;8mto avoid one.\u{1B}[0m\u{1B}[48;5;8m                      \u{1B}[0m",
    "\u{1B}[0m\u{1B}[48;5;8m                                     \u{1B}[0m",
    "\u{1B}[0m\u{1B}[48;5;8m  \u{1B}[0m\u{1B}[38;5;15m\u{1B}[48;5;8mAlso cover the \u{1B}[0m\u{1B}[1m\u{1B}[38;5;15m\u{1B}[48;5;8mfalling\u{1B}[0m\u{1B}[38;5;15m\u{1B}[48;5;8m direction, \u{1B}[0m\u{1B}[48;5;8m \u{1B}[0m",
    "\u{1B}[0m\u{1B}[48;5;8m  \u{1B}[0m\u{1B}[38;5;15m\u{1B}[48;5;8mwhich the notes name and which is \u{1B}[0m\u{1B}[48;5;8m \u{1B}[0m",
    "\u{1B}[0m\u{1B}[48;5;8m  \u{1B}[0m\u{1B}[38;5;15m\u{1B}[48;5;8measy to miss: the low water mark\u{1B}[0m\u{1B}[48;5;8m   \u{1B}[0m",
    "\u{1B}[0m\u{1B}[48;5;8m  \u{1B}[0m\u{1B}[38;5;15m\u{1B}[48;5;8mstill shown for a port after noon \u{1B}[0m\u{1B}[48;5;8m \u{1B}[0m",
    "\u{1B}[0m\u{1B}[48;5;8m  \u{1B}[0m\u{1B}[38;5;15m\u{1B}[48;5;8mis a separate fault. The\u{1B}[0m\u{1B}[48;5;8m           \u{1B}[0m",
    "\u{1B}[0m\u{1B}[48;5;8m  \u{1B}[0m\u{1B}[38;5;15m\u{1B}[48;5;8msummer and winter forms of the row\u{1B}[0m\u{1B}[48;5;8m \u{1B}[0m",
    "\u{1B}[0m\u{1B}[48;5;8m  \u{1B}[0m\u{1B}[38;5;15m\u{1B}[48;5;8mhave no time field and must not\u{1B}[0m\u{1B}[48;5;8m    \u{1B}[0m",
    "\u{1B}[0m\u{1B}[48;5;8m  \u{1B}[0m\u{1B}[38;5;15m\u{1B}[48;5;8mtake any value.\u{1B}[0m\u{1B}[48;5;8m                    \u{1B}[0m",
    "\u{1B}[0m\u{1B}[48;5;8m                                     \u{1B}[0m",
    "\u{1B}[0m\u{1B}[48;5;8m  \u{1B}[0m\u{1B}[38;5;15m\u{1B}[48;5;8mCheck: \u{1B}[0m\u{1B}[38;5;12m\u{1B}[48;5;8mthe whole port list\u{1B}[0m\u{1B}[38;5;15m\u{1B}[48;5;8m, \u{1B}[0m\u{1B}[48;5;8m       \u{1B}[0m",
    "\u{1B}[0m\u{1B}[48;5;8m  \u{1B}[0m\u{1B}[38;5;12m\u{1B}[48;5;8mafter each edit here\u{1B}[0m\u{1B}[38;5;15m\u{1B}[48;5;8m, plus \u{1B}[0m\u{1B}[48;5;8m        \u{1B}[0m",
    "\u{1B}[0m\u{1B}[48;5;8m  \u{1B}[0m\u{1B}[38;5;15m\u{1B}[48;5;8mthe one harbour sheet that has\u{1B}[0m\u{1B}[48;5;8m     \u{1B}[0m",
    "\u{1B}[0m\u{1B}[48;5;8m  \u{1B}[0m\u{1B}[38;5;15m\u{1B}[48;5;8mthe flood tide if touched, and no\u{1B}[0m\u{1B}[48;5;8m  \u{1B}[0m",
    "\u{1B}[0m\u{1B}[48;5;8m  \u{1B}[0m\u{1B}[38;5;12m\u{1B}[48;5;8mwarnings\u{1B}[0m\u{1B}[38;5;15m\u{1B}[48;5;8m. Run under \u{1B}[0m\u{1B}[48;5;8m               \u{1B}[0m",
    "\u{1B}[0m\u{1B}[48;5;8m  \u{1B}[0m\u{1B}[38;5;15m\u{1B}[48;5;8mscripts/print-tide-sheets.sh – two\u{1B}[0m\u{1B}[48;5;8m \u{1B}[0m",
    "\u{1B}[0m\u{1B}[48;5;8m  \u{1B}[0m\u{1B}[38;5;15m\u{1B}[48;5;8mother ports share the one printer\u{1B}[0m\u{1B}[48;5;8m  \u{1B}[0m",
    "\u{1B}[0m\u{1B}[48;5;8m  \u{1B}[0m\u{1B}[38;5;15m\u{1B}[48;5;8mand any of them may begin a long \u{1B}[0m\u{1B}[48;5;8m  \u{1B}[0m",
    "\u{1B}[0m\u{1B}[48;5;8m  \u{1B}[0m\u{1B}[38;5;15m\u{1B}[48;5;8mprint. Use \u{1B}[0m\u{1B}[38;5;12m\u{1B}[48;5;8mthe pier log\u{1B}[0m\u{1B}[38;5;15m\u{1B}[48;5;8m for times\u{1B}[0m\u{1B}[48;5;8m  \u{1B}[0m",
    "\u{1B}[0m\u{1B}[48;5;8m  \u{1B}[0m\u{1B}[38;5;15m\u{1B}[48;5;8mand do not round up an hour. Stop\u{1B}[0m\u{1B}[48;5;8m  \u{1B}[0m",
    "\u{1B}[0m\u{1B}[48;5;8m  \u{1B}[0m\u{1B}[38;5;15m\u{1B}[48;5;8mwhen the rows agree and \u{1B}[0m\u{1B}[38;5;12m\u{1B}[48;5;8mprint a \u{1B}[0m\u{1B}[48;5;8m   \u{1B}[0m",
    "\u{1B}[0m\u{1B}[48;5;8m  \u{1B}[0m\u{1B}[38;5;12m\u{1B}[48;5;8mone-page summary\u{1B}[0m\u{1B}[38;5;15m\u{1B}[48;5;8m.\u{1B}[0m\u{1B}[48;5;8m                  \u{1B}[0m",
    "     ",
    "\u{1B}[0m\u{1B}[38;5;15m⏺ \u{1B}[0mI'll start by reading the plan,",
    "  then the guide for contributors,",
    "  (already loaded above) and the two",
    "  test files the plan names.",
    "",
    "\u{1B}[0m\u{1B}[38;5;7m⏺ \u{1B}[0mReading tests/harbours/test_north_pi",
    "  er_gauges.py",
    "\u{1B}[0m\u{1B}[38;5;7m  ⎿  tests/harbours/test_north_pier_ga\u{1B}[0m",
    "     \u{1B}[0m\u{1B}[38;5;7muges.py\u{1B}[0m",
    "",
    "\u{1B}[0m\u{1B}[38;5;9m✶\u{1B}[0m \u{1B}[0m\u{1B}[38;5;9mImpr\u{1B}[0m\u{1B}[38;5;11movi\u{1B}[0m\u{1B}[38;5;9msing… \u{1B}[0m\u{1B}[38;5;7m(1m 11s · \u{1B}[0m\u{1B}[38;2;185;185;185mthinking\u{1B}[0m\u{1B}[38;5;7m)\u{1B}[0m",
    "\u{1B}[0m\u{1B}[38;5;7m  ⎿ \u{A0}Tip: Use /btw to ask a quick \u{1B}[0m",
    "     \u{1B}[0m\u{1B}[38;5;7mside question without \u{1B}[0m",
    "     \u{1B}[0m\u{1B}[38;5;7minterrupting Claude's current \u{1B}[0m",
    "     \u{1B}[0m\u{1B}[38;5;7mwork\u{1B}[0m",
    "",
    "\u{1B}[0m\u{1B}[38;5;7m────────────────── north-pier-gauge ─\u{1B}[0m",
    "\u{1B}[0m\u{1B}[38;5;7m❯\u{A0}\u{1B}[0m",
    "\u{1B}[0m\u{1B}[38;5;7m─────────────────────────────────────\u{1B}[0m",
    "  \u{1B}[0m\u{1B}[1m\u{1B}[38;5;2mINSERT\u{1B}[0m\u{1B}[38;5;8m | \u{1B}[0m\u{1B}[38;5;3m~/co/tide-tables/north-p…\u{1B}[0m",
    "  \u{1B}[0m\u{1B}[38;5;11m⏵⏵ auto mode on\u{1B}[0m\u{1B}[38;5;7m (shift+tab to  · \u{1B}[0m",
  ].joined(separator: "\n")

  /// Sent user turns at rows 7 and 9, and the composer's caret at row 53.
  static let claudeCodeSentUserTurns = [
    "",
    "\u{1B}[0m\u{1B}[38;5;9m ▐\u{1B}[0m\u{1B}[38;5;9m\u{1B}[48;5;0m▛███▛█   \u{1B}[0m\u{1B}[1mClaude Code \u{1B}[0m\u{1B}[38;5;7mv2.1.241\u{1B}[0m",
    "\u{1B}[0m\u{1B}[38;5;9m▝▜\u{1B}[0m\u{1B}[38;5;9m\u{1B}[48;5;0m█████\u{1B}[0m\u{1B}[38;5;9m█▀  \u{1B}[0m\u{1B}[38;5;7mOpus 5 (1M context) with basic effort · Claude Lab\u{1B}[0m",
    "\u{1B}[0m\u{1B}[38;5;9m  ▝▝ ▝▝    \u{1B}[0m\u{1B}[38;5;7m~/projects/example-notes\u{1B}[0m",
    "",
    " \u{1B}[0m\u{1B}[38;5;11m⚠ 1 MCP server needs authentication\u{1B}[0m\u{1B}[38;5;7m · run /mcp\u{1B}[0m",
    "",
    "\u{1B}[0m\u{1B}[38;5;7m\u{1B}[48;5;8m❯\u{1B}[0m\u{1B}[48;5;8m \u{1B}[0m\u{1B}[38;5;15m\u{1B}[48;5;8m/clear\u{1B}[0m\u{1B}[48;5;8m                                                                                                                                                 \u{1B}[0m",
    "",
    "\u{1B}[0m\u{1B}[38;5;7m\u{1B}[48;5;8m❯\u{1B}[0m\u{1B}[48;5;8m \u{1B}[0m\u{1B}[38;5;15m\u{1B}[48;5;8m/rename notes\u{1B}[0m\u{1B}[48;5;8m \u{1B}[0m",
    "\u{1B}[0m\u{1B}[38;5;7m  ⎿  \u{1B}[0mSession renamed to: notes",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "                                                                                                                 \u{1B}[0m\u{1B}[38;5;10m✔ Update installed · Restart to update\u{1B}[0m",
    "\u{1B}[0m\u{1B}[38;5;14m─────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────\u{1B}[0m\u{1B}[38;5;0m\u{1B}[48;5;14m notes \u{1B}[0m\u{1B}[38;5;14m─\u{1B}[0m",
    "❯\u{A0}",
    "\u{1B}[0m\u{1B}[38;5;14m─────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────\u{1B}[0m",
    "  \u{1B}[0m\u{1B}[1m\u{1B}[38;5;2mINSERT\u{1B}[0m\u{1B}[38;5;8m | \u{1B}[0m\u{1B}[38;5;3m~/p/example-notes\u{1B}[0m\u{1B}[38;5;7m \u{1B}[0m\u{1B}[38;5;8mon\u{1B}[0m\u{1B}[38;5;7m \u{1B}[0m\u{1B}[38;5;5m main\u{1B}[0m\u{1B}[38;5;7m                                                                                    \u{1B}[0m\u{1B}[38;5;8mctx:-- · \u{1B}[0m\u{1B}[38;5;6mOpus 5 (1M context)\u{1B}[0m",
    "  \u{1B}[0m\u{1B}[38;5;11m⏵⏵ auto mode on\u{1B}[0m\u{1B}[38;5;7m (shift+tab to cycle) · ← 1 agent\u{1B}[0m",
    "                                                                                                                                                    \u{1B}[0m\u{1B}[38;5;10m/rc\u{1B}[0m",
  ].joined(separator: "\n")

  /// The only record glyph is a system notice (foreground 11), not a message.
  static let claudeCodeSystemNoticeOnly = [
    "",
    "\u{1B}[0m\u{1B}[38;5;9m╭─── Claude Code \u{1B}[0m\u{1B}[38;5;7mv2.1.241 \u{1B}[0m\u{1B}[38;5;9m──────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────╮\u{1B}[0m",
    "\u{1B}[0m\u{1B}[38;5;9m│                                                    \u{1B}[0m\u{1B}[2m\u{1B}[38;5;9m│ \u{1B}[0m\u{1B}[1m\u{1B}[38;5;9mTips for getting started                                                                         \u{1B}[0m\u{1B}[38;5;9m│\u{1B}[0m",
    "\u{1B}[0m\u{1B}[38;5;9m│                \u{1B}[0m\u{1B}[1mWelcome back Jordan!                \u{1B}[0m\u{1B}[2m\u{1B}[38;5;9m│ \u{1B}[0mAsk Claude to create a new app or clone a repository                                             \u{1B}[0m\u{1B}[38;5;9m│\u{1B}[0m",
    "\u{1B}[0m\u{1B}[38;5;9m│                                                    \u{1B}[0m\u{1B}[2m\u{1B}[38;5;9m│ \u{1B}[0m\u{1B}[38;5;9m──────────────────────────────────────────────────────────────────────────────────────────────── │\u{1B}[0m",
    "\u{1B}[0m\u{1B}[38;5;9m│                       ▐\u{1B}[0m\u{1B}[38;5;9m\u{1B}[48;5;0m▛███▛█                      \u{1B}[0m\u{1B}[2m\u{1B}[38;5;9m│ \u{1B}[0m\u{1B}[1m\u{1B}[38;5;9mWhat's new                                                                                       \u{1B}[0m\u{1B}[38;5;9m│\u{1B}[0m",
    "\u{1B}[0m\u{1B}[38;5;9m│                      ▝▜\u{1B}[0m\u{1B}[38;5;9m\u{1B}[48;5;0m█████\u{1B}[0m\u{1B}[38;5;9m█▀                     \u{1B}[0m\u{1B}[2m\u{1B}[38;5;9m│ \u{1B}[0mBug fixes and reliability improvements                                                           \u{1B}[0m\u{1B}[38;5;9m│\u{1B}[0m",
    "\u{1B}[0m\u{1B}[38;5;9m│                        ▝▝ ▝▝                       \u{1B}[0m\u{1B}[2m\u{1B}[38;5;9m│ \u{1B}[0mBug fixes and reliability improvements                                                           \u{1B}[0m\u{1B}[38;5;9m│\u{1B}[0m",
    "\u{1B}[0m\u{1B}[38;5;9m│   \u{1B}[0m\u{1B}[38;5;7mOpus 5 (1M context) with basi… · Claude Lab ·    \u{1B}[0m\u{1B}[2m\u{1B}[38;5;9m│ \u{1B}[0mCost estimates (`/cost`, status line, `--max-budget-usd`) now include the 1.1× US-only-inferenc… \u{1B}[0m\u{1B}[38;5;9m│\u{1B}[0m",
    "\u{1B}[0m\u{1B}[38;5;9m│   \u{1B}[0m\u{1B}[38;5;7mjordan@example.com's Organization                \u{1B}[0m\u{1B}[2m\u{1B}[38;5;9m│ \u{1B}[0m\u{1B}[3m\u{1B}[38;5;7m/release-notes for more                                                                          \u{1B}[0m\u{1B}[38;5;9m│\u{1B}[0m",
    "\u{1B}[0m\u{1B}[38;5;9m│                  \u{1B}[0m\u{1B}[38;5;7m~/garden-sensors                  \u{1B}[0m\u{1B}[2m\u{1B}[38;5;9m│                                                                                                  \u{1B}[0m\u{1B}[38;5;9m│\u{1B}[0m",
    "\u{1B}[0m\u{1B}[38;5;9m╰───────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────╯\u{1B}[0m",
    "",
    " \u{1B}[0m\u{1B}[38;5;11m⚠ 1 MCP server needs authentication\u{1B}[0m\u{1B}[38;5;7m · run /mcp\u{1B}[0m",
    "",
    "\u{1B}[0m\u{1B}[38;5;11m⏺ Remote Control disconnected — Session creation failed — see debug log — run /remote-control to reconnect\u{1B}[0m",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "                                                                                                                 \u{1B}[0m\u{1B}[38;5;10m✔ Update installed · Restart to update\u{1B}[0m",
    "\u{1B}[0m\u{1B}[38;5;14m────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────\u{1B}[0m\u{1B}[38;5;0m\u{1B}[48;5;14m garden-sensors \u{1B}[0m\u{1B}[38;5;14m─\u{1B}[0m",
    "❯\u{A0}",
    "\u{1B}[0m\u{1B}[38;5;14m─────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────\u{1B}[0m",
    "  \u{1B}[0m\u{1B}[1m\u{1B}[38;5;2mINSERT\u{1B}[0m\u{1B}[38;5;8m | \u{1B}[0m\u{1B}[38;5;3m~/garden-sensors\u{1B}[0m\u{1B}[38;5;7m                                                                                              \u{1B}[0m\u{1B}[38;5;8mctx:-- · \u{1B}[0m\u{1B}[38;5;6mOpus 5 (1M context)\u{1B}[0m",
    "  \u{1B}[0m\u{1B}[38;5;11m⏵⏵ auto mode on\u{1B}[0m\u{1B}[38;5;7m (shift+tab to cycle) · ← 1 agent\u{1B}[0m",
    "                                                                                                                                                    \u{1B}[0m\u{1B}[38;5;10m/rc\u{1B}[0m",
  ].joined(separator: "\n")

  /// A fresh pane with no record glyph anywhere.
  static let claudeCodeFreshSession = [
    "",
    "\u{1B}[0m\u{1B}[38;5;9m ▐\u{1B}[0m\u{1B}[38;5;9m\u{1B}[48;5;0m▛███▛█   \u{1B}[0m\u{1B}[1mClaude Code \u{1B}[0m\u{1B}[38;5;7mv2.1.241\u{1B}[0m",
    "\u{1B}[0m\u{1B}[38;5;9m▝▜\u{1B}[0m\u{1B}[38;5;9m\u{1B}[48;5;0m█████\u{1B}[0m\u{1B}[38;5;9m█▀  \u{1B}[0m\u{1B}[38;5;7mOpus 5 (1M context) with basic effort · Claude Lab\u{1B}[0m",
    "\u{1B}[0m\u{1B}[38;5;9m  ▝▝ ▝▝    \u{1B}[0m\u{1B}[38;5;7m/Users/example\u{1B}[0m",
    "",
    " \u{1B}[0m\u{1B}[38;5;11m⚠ 1 MCP server needs authentication\u{1B}[0m\u{1B}[38;5;7m · run /mcp\u{1B}[0m",
    "",
    " \u{1B}[0m\u{1B}[2m▎ \u{1B}[0m\u{1B}[38;5;7mUsing Opus 5 (1M context) (from .claude/settings.json) · /model\u{1B}[0m",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "",
    "                                                                                                                                                                                                                                                                               \u{1B}[0m\u{1B}[38;5;10m✔ Update installed · Restart to update\u{1B}[0m",
    "\u{1B}[0m\u{1B}[38;5;7m───────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────\u{1B}[0m",
    "❯\u{A0}",
    "\u{1B}[0m\u{1B}[38;5;7m───────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────\u{1B}[0m",
    "  \u{1B}[0m\u{1B}[1m\u{1B}[38;5;2mINSERT\u{1B}[0m\u{1B}[38;5;8m | \u{1B}[0m\u{1B}[38;5;3m~\u{1B}[0m\u{1B}[38;5;7m              \u{1B}[0m\u{1B}[38;5;8mctx:-- · \u{1B}[0m\u{1B}[38;5;6mOpus 5 (1M context)                                                                                                                                                                                                                                                            \u{1B}[0m\u{1B}[38;5;10m/rc\u{1B}[0m",
    "  \u{1B}[0m\u{1B}[38;5;11m⏵⏵ auto mode on\u{1B}[0m\u{1B}[38;5;7m (shift+tab to cycle) · ← 1 agent\u{1B}[0m",
  ].joined(separator: "\n")

  /// Row 21, `❯ ping me when they're done`, is unsent composer text. The message rows above it
  /// continue something that began above the fold, so nothing here may be marked.
  static let claudeCodeComposerText = [
    "    \u{1B}[0m\u{1B}[3mthe high mark\u{1B}[0m before you print the new sheet. A",
    "    tide gauge cannot report a level it missed",
    "    last night, just as it cannot show a storm surge",
    "    before it has reached the jetty – find that in",
    "    the pier log first, and do not guess at it here.",
    "    One more rule: no hand-picked level or hour,",
    "    because the gauge's own reading is the truth,",
    "    and a copied figure keeps an old tide when",
    "    the sheet should show today's water.",
    "  - \u{1B}[0m\u{1B}[1mPort\u{1B}[0m – choose where a buoy goes on purpose, not",
    "    by reflex. \u{1B}[0m\u{1B}[38;5;12msouth_jetty \u{1B}[0mmay need a second marker,",
    "    but \"say why it cannot use the old one\" is the",
    "    rule that keeps the buoy count to a size",
    "    the crew can tend.",
    "",
    "  The summer table stays here – I'll write it down",
    "  after the readings have landed.",
    "",
    "\u{1B}[0m\u{1B}[38;5;7m✻ Brewed for 4m 32s · 1 shell still running\u{1B}[0m",
    "            \u{1B}[0m\u{1B}[38;5;10m✔ Update installed · Restart to update\u{1B}[0m",
    "\u{1B}[0m\u{1B}[38;5;14m───────────────────────────────────────────\u{1B}[0m\u{1B}[38;5;0m\u{1B}[48;5;14m harbour \u{1B}[0m\u{1B}[38;5;14m─\u{1B}[0m",
    "❯\u{A0}\u{1B}[0m\u{1B}[2mping me when they're done\u{1B}[0m",
    "\u{1B}[0m\u{1B}[38;5;14m────────────────────────────────────────────────────\u{1B}[0m",
    "  \u{1B}[0m\u{1B}[1m\u{1B}[38;5;2mINSERT\u{1B}[0m\u{1B}[38;5;8m | \u{1B}[0m\u{1B}[38;5;3m~/co/tide-tables\u{1B}[0m\u{1B}[38;5;7m \u{1B}[0m\u{1B}[38;5;8mon\u{1B}[0m\u{1B}[38;5;7m \u{1B}[0m\u{1B}[38;5;5m main\u{1B}[0m\u{1B}[38;5;7m \u{1B}[0m\u{1B}[38;5;4m?1\u{1B}[0m\u{1B}[38;5;7m \u{1B}[0m\u{1B}[38;5;2mctx:50%\u{1B}[0m\u{1B}[38;5;8m ·…\u{1B}[0m",
    "  \u{1B}[0m\u{1B}[38;5;11m⏵⏵ auto mode on\u{1B}[0m\u{1B}[38;5;7m · \u{1B}[0m\u{1B}[38;5;14m1 shell\u{1B}[0m\u{1B}[38;5;7m · ← 1 agent\u{1B}[0m",
  ].joined(separator: "\n")
}

extension PaneScreenFixture {
  /// Every capture, for assertions that must hold on all of them.
  static let all = [
    claudeCodeAssistantMessage,
    claudeCodeSentUserTurns,
    claudeCodeSystemNoticeOnly,
    claudeCodeFreshSession,
    claudeCodeComposerText,
  ]
}

/// The bottom rows of screens from Claude Code 2.1.329, one per mode, cycled with Shift-Tab
/// (#166). Read as Driverr reads each transport: herdr 0.9.5 `pane read --source visible
/// --format ansi`, whose rows end in CR LF; hc 0.1.21 `terminal.read`, which carries no SGR at
/// all; and tmux 3.7c `capture-pane -p -e`, which writes the sixteen colours as 30-37 and
/// 90-97. The session's directory and the usage figures in the status line are edited to the
/// same length. Everything else is as captured.
///
/// The cycle was manual, accept edits, plan, auto, and back to manual.
extension PaneScreenFixture {
  /// Manual mode on the herdr TUI, 38 columns: `⏸ manual mode on` under two status-line rows.
  static let claudeCodeManualOnTUI = [
    "\r",
    "                  \u{1B}[0m\u{1B}[2m\u{1B}[38;5;7m◐ medium · /effort\u{1B}[0m\r",
    "\u{1B}[0m\u{1B}[38;5;7m──────────────────────────────────────\u{1B}[0m\r",
    "❯\u{A0}\u{1B}[0m\u{1B}[2mTry \"write a test for <filepath>\"\u{1B}[0m\r",
    "\u{1B}[0m\u{1B}[38;5;7m──────────────────────────────────────\u{1B}[0m\r",
    "  \u{1B}[0m\u{1B}[1m\u{1B}[38;5;2mINSERT\u{1B}[0m\u{1B}[38;5;8m | \u{1B}[0m\u{1B}[38;5;3mharbour-sheets\u{1B}[0m\r",
    "  \u{1B}[0m\u{1B}[38;5;8mctx:-- · \u{1B}[0m\u{1B}[38;5;2mfb:0%\u{1B}[0m\u{1B}[38;5;8m · \u{1B}[0m\u{1B}[38;5;6mHaiku 5.5\u{1B}[0m\r",
    "  \u{1B}[0m\u{1B}[38;5;7m⏸ manual mode on\u{1B}[0m\u{1B}[2m\u{1B}[38;5;7m · ← 1 agent\u{1B}[0m",
  ].joined(separator: "\n")

  /// Accept edits on the herdr TUI, 38 columns.
  static let claudeCodeAcceptEditsOnTUI = [
    "\r",
    "                  \u{1B}[0m\u{1B}[2m\u{1B}[38;5;7m◐ medium · /effort\u{1B}[0m\r",
    "\u{1B}[0m\u{1B}[38;5;7m──────────────────────────────────────\u{1B}[0m\r",
    "❯\u{A0}\u{1B}[0m\u{1B}[2mTry \"write a test for <filepath>\"\u{1B}[0m\r",
    "\u{1B}[0m\u{1B}[38;5;7m──────────────────────────────────────\u{1B}[0m\r",
    "  \u{1B}[0m\u{1B}[1m\u{1B}[38;5;2mINSERT\u{1B}[0m\u{1B}[38;5;8m | \u{1B}[0m\u{1B}[38;5;3mharbour-sheets\u{1B}[0m\r",
    "  \u{1B}[0m\u{1B}[38;5;8mctx:-- · \u{1B}[0m\u{1B}[38;5;2m5h:4%\u{1B}[0m\u{1B}[38;5;8m · \u{1B}[0m\u{1B}[38;5;2mwk:22%\u{1B}[0m\u{1B}[38;5;8m · \u{1B}[0m\u{1B}[38;5;2mfb:0%\u{1B}[0m\u{1B}[38;5;8m ·…\u{1B}[0m\r",
    "  \u{1B}[0m\u{1B}[38;5;13m⏵⏵ accept edits on\u{1B}[0m\u{1B}[2m\u{1B}[38;5;7m · ← 1 agent\u{1B}[0m",
  ].joined(separator: "\n")

  /// Plan mode on the herdr TUI, 38 columns, with the same `⏸` glyph as manual.
  static let claudeCodePlanOnTUI = [
    "\r",
    "  \u{1B}[0m\u{1B}[2m\u{1B}[38;5;7mAdvisor Tool (experimental) is on…\u{1B}[0m\r",
    "\u{1B}[0m\u{1B}[38;5;7m──────────────────────────────────────\u{1B}[0m\r",
    "❯\u{A0}\u{1B}[0m\u{1B}[2mTry \"write a test for <filepath>\"\u{1B}[0m\r",
    "\u{1B}[0m\u{1B}[38;5;7m──────────────────────────────────────\u{1B}[0m\r",
    "  \u{1B}[0m\u{1B}[1m\u{1B}[38;5;2mINSERT\u{1B}[0m\u{1B}[38;5;8m | \u{1B}[0m\u{1B}[38;5;3mharbour-sheets\u{1B}[0m\r",
    "  \u{1B}[0m\u{1B}[38;5;8mctx:-- · \u{1B}[0m\u{1B}[38;5;2m5h:4%\u{1B}[0m\u{1B}[38;5;8m · \u{1B}[0m\u{1B}[38;5;2mwk:22%\u{1B}[0m\u{1B}[38;5;8m · \u{1B}[0m\u{1B}[38;5;2mfb:0%\u{1B}[0m\u{1B}[38;5;8m ·…\u{1B}[0m\r",
    "  \u{1B}[0m\u{1B}[38;5;14m⏸ plan mode on\u{1B}[0m\u{1B}[2m\u{1B}[38;5;7m · ← 1 agent\u{1B}[0m",
  ].joined(separator: "\n")

  /// Auto mode on the herdr TUI, 38 columns.
  static let claudeCodeAutoOnTUI = [
    "\r",
    "  \u{1B}[0m\u{1B}[2m\u{1B}[38;5;7mAdvisor Tool (experimental) is on…\u{1B}[0m\r",
    "\u{1B}[0m\u{1B}[38;5;7m──────────────────────────────────────\u{1B}[0m\r",
    "❯\u{A0}\u{1B}[0m\u{1B}[2mTry \"write a test for <filepath>\"\u{1B}[0m\r",
    "\u{1B}[0m\u{1B}[38;5;7m──────────────────────────────────────\u{1B}[0m\r",
    "  \u{1B}[0m\u{1B}[1m\u{1B}[38;5;2mINSERT\u{1B}[0m\u{1B}[38;5;8m | \u{1B}[0m\u{1B}[38;5;3mharbour-sheets\u{1B}[0m\r",
    "  \u{1B}[0m\u{1B}[38;5;8mctx:-- · \u{1B}[0m\u{1B}[38;5;2m5h:4%\u{1B}[0m\u{1B}[38;5;8m · \u{1B}[0m\u{1B}[38;5;2mwk:22%\u{1B}[0m\u{1B}[38;5;8m · \u{1B}[0m\u{1B}[38;5;2mfb:0%\u{1B}[0m\u{1B}[38;5;8m ·…\u{1B}[0m\r",
    "  \u{1B}[0m\u{1B}[38;5;11m⏵⏵ auto mode on\u{1B}[0m\u{1B}[2m\u{1B}[38;5;7m · ← 1 agent\u{1B}[0m",
  ].joined(separator: "\n")

  /// Manual mode on a herdr-core terminal, 40 columns. `terminal.read` carries no SGR at all.
  static let claudeCodeManualOnCore = [
    "",
    "                    ◐ medium · /effort",
    "────────────────────────────────────────",
    "❯\u{A0}Try \"write a test for <filepath>\"",
    "────────────────────────────────────────",
    "  INSERT | harbour-sheets",
    "  ctx:-- · Haiku 5.5",
    "  ⏸ manual mode on · ← 1 agent",
  ].joined(separator: "\n")

  /// Plan mode on a herdr-core terminal, 40 columns, with the hint after it.
  static let claudeCodePlanOnCore = [
    "",
    "                    ◐ medium · /effort",
    "────────────────────────────────────────",
    "❯\u{A0}Try \"write a test for <filepath>\"",
    "────────────────────────────────────────",
    "  INSERT | harbour-sheets",
    "  ctx:-- · Sonnet 5.5",
    "  ⏸ plan mode on (shift+tab to cycle)",
  ].joined(separator: "\n")

  /// Accept edits on tmux, 40 columns. tmux writes the sixteen colours as 30-37 and 90-97.
  static let claudeCodeAcceptEditsOnTmux = [
    "",
    "  \u{1B}[2m\u{1B}[37mAdvisor Tool (experimental) is on a…\u{1B}[0m",
    "\u{1B}[37m────────────────────────────────────────",
    "\u{1B}[39m❯\u{A0}\u{1B}[2mTry \"edit <filepath> to…\"\u{1B}[0m",
    "\u{1B}[37m────────────────────────────────────────",
    "\u{1B}[39m  \u{1B}[1m\u{1B}[32mINSERT\u{1B}[0m\u{1B}[90m | \u{1B}[33mharbour-sheets\u{1B}[39m",
    "  \u{1B}[90mctx:-- · \u{1B}[32m5h:7%\u{1B}[90m · \u{1B}[32mwk:22%\u{1B}[90m · \u{1B}[32mfb:0%\u{1B}[90m · \u{1B}[36mH…\u{1B}[39m",
    "  \u{1B}[95m⏵⏵ accept edits on\u{1B}[2m\u{1B}[37m · ← 1 agent\u{1B}[0m",
  ].joined(separator: "\n")

  /// Auto mode on tmux, 40 columns, with the hint after it.
  static let claudeCodeAutoOnTmux = [
    "",
    "  \u{1B}[2m\u{1B}[37mAdvisor Tool (experimental) is on a…\u{1B}[0m",
    "\u{1B}[37m────────────────────────────────────────",
    "\u{1B}[39m❯\u{A0}\u{1B}[2mTry \"edit <filepath> to…\"\u{1B}[0m",
    "\u{1B}[37m────────────────────────────────────────",
    "\u{1B}[39m  \u{1B}[1m\u{1B}[32mINSERT\u{1B}[0m\u{1B}[90m | \u{1B}[33mharbour-sheets\u{1B}[39m",
    "  \u{1B}[90mctx:-- · \u{1B}[32m5h:7%\u{1B}[90m · \u{1B}[32mwk:22%\u{1B}[90m · \u{1B}[32mfb:0%\u{1B}[90m · \u{1B}[36mH…\u{1B}[39m",
    "  \u{1B}[93m⏵⏵ auto mode on\u{1B}[2m\u{1B}[37m (shift+tab to cycle)\u{1B}[0m",
  ].joined(separator: "\n")

  /// Manual mode on tmux at 18 columns: the row is cut to `⏸ manual mode`, with no `on`.
  static let claudeCodeManualAt18 = [
    "",
    "   \u{1B}[92m✔ Update ins…\u{1B}[39m",
    "\u{1B}[37m──────────────────",
    "\u{1B}[39m❯\u{A0}\u{1B}[2mTry \"edit <file…",
    "\u{1B}[0m\u{1B}[37m──────────────────",
    "\u{1B}[39m  \u{1B}[1m\u{1B}[32mINSERT\u{1B}[0m\u{1B}[90m | \u{1B}[33mharb…\u{1B}[39m",
    "  \u{1B}[90mctx:-- · \u{1B}[32m5h:7…\u{1B}[39m",
    "  \u{1B}[37m⏸ manual mode \u{1B}[39m",
  ].joined(separator: "\n")

  /// Accept edits on tmux at 18 columns: the row is cut to `⏵⏵ accept  · …`, which names no mode.
  static let claudeCodeAcceptEditsAt18 = [
    "",
    "   \u{1B}[92m✔ Update ins…\u{1B}[39m",
    "\u{1B}[37m──────────────────",
    "\u{1B}[39m❯\u{A0}\u{1B}[2mTry \"edit <file…",
    "\u{1B}[0m\u{1B}[37m──────────────────",
    "\u{1B}[39m  \u{1B}[1m\u{1B}[32mINSERT\u{1B}[0m\u{1B}[90m | \u{1B}[33mharb…\u{1B}[39m",
    "  \u{1B}[90mctx:-- · \u{1B}[32m5h:7…\u{1B}[39m",
    "  \u{1B}[95m⏵⏵ accept \u{1B}[2m\u{1B}[37m · …\u{1B}[0m",
  ].joined(separator: "\n")

  /// Manual mode on tmux, 40 columns, while Claude works: the spinner is up and the mode row
  /// stays under the composer.
  static let claudeCodeManualWhileWorking = [
    "\u{1B}[91m\u{1B}[49m✽\u{1B}[39m \u{1B}[91mActi\u{1B}[93moni\u{1B}[91mng… \u{1B}[2m\u{1B}[37m(1s · thinking)\u{1B}[0m",
    "                    \u{1B}[2m\u{1B}[37m◐ medium · /effort\u{1B}[0m",
    "\u{1B}[37m────────────────────────────────────────",
    "\u{1B}[2m❯\u{A0}\u{1B}[0m",
    "\u{1B}[37m────────────────────────────────────────",
    "\u{1B}[39m  \u{1B}[1m\u{1B}[32mINSERT\u{1B}[0m\u{1B}[90m | \u{1B}[33mharbour-sheets\u{1B}[39m",
    "  \u{1B}[90mctx:-- · \u{1B}[32m5h:8%\u{1B}[90m · \u{1B}[32mwk:22%\u{1B}[90m · \u{1B}[32mfb:0%\u{1B}[90m · \u{1B}[36mH…\u{1B}[39m",
    "  \u{1B}[37m⏸ manual mode on\u{1B}[2m · ← 1 agent\u{1B}[0m",
  ].joined(separator: "\n")
}

/// The bottom rows of screens from Claude Code 2.1.335 with vim editor mode on, one per mode,
/// cycled with Shift-Tab. Read as Driverr reads the herdr TUI (`pane read --source visible
/// --format ansi`), 50 columns. In INSERT the mode row opens with `-- INSERT --`, which
/// 2.1.329 did not draw. 2.1.330 drew it too. In NORMAL the row has no prefix.
extension PaneScreenFixture {
  /// Manual mode, vim INSERT: the row opens `-- INSERT --`.
  static let claudeCodeVimInsertManual = [
    "  \u{1B}[0m\u{1B}[2m\u{1B}[38;5;7mAdvisor Tool (experimental) is on and may use…\u{1B}[0m\r",
    "\u{1B}[0m\u{1B}[38;5;7m──────────────────────────────────────────────────\u{1B}[0m\r",
    "❯\u{A0}\u{1B}[0m\u{1B}[2mTry \"fix typecheck errors\"\u{1B}[0m\r",
    "\u{1B}[0m\u{1B}[38;5;7m──────────────────────────────────────────────────\u{1B}[0m\r",
    "  \u{1B}[0m\u{1B}[1m\u{1B}[38;5;2mINSERT\u{1B}[0m\u{1B}[38;5;8m | \u{1B}[0m\u{1B}[38;5;3mharbour-sheets\u{1B}[0m\r",
    "  \u{1B}[0m\u{1B}[38;5;8mctx:-- · \u{1B}[0m\u{1B}[38;5;2mfb:0%\u{1B}[0m\u{1B}[38;5;8m · \u{1B}[0m\u{1B}[38;5;6mHaiku 5.5\u{1B}[0m\r",
    "  \u{1B}[0m\u{1B}[2m\u{1B}[38;5;7m-- INSERT --\u{1B}[0m \u{1B}[0m\u{1B}[38;5;7m⏸ manual mode on\u{1B}[0m\u{1B}[2m\u{1B}[38;5;7m · ← 1 agent\u{1B}[0m",
  ].joined(separator: "\n")

  /// Accept edits, vim INSERT.
  static let claudeCodeVimInsertAcceptEdits = [
    "  \u{1B}[0m\u{1B}[2m\u{1B}[38;5;7mAdvisor Tool (experimental) is on and may use…\u{1B}[0m\r",
    "\u{1B}[0m\u{1B}[38;5;7m──────────────────────────────────────────────────\u{1B}[0m\r",
    "❯\u{A0}\u{1B}[0m\u{1B}[2mTry \"fix typecheck errors\"\u{1B}[0m\r",
    "\u{1B}[0m\u{1B}[38;5;7m──────────────────────────────────────────────────\u{1B}[0m\r",
    "  \u{1B}[0m\u{1B}[1m\u{1B}[38;5;2mINSERT\u{1B}[0m\u{1B}[38;5;8m | \u{1B}[0m\u{1B}[38;5;3mharbour-sheets\u{1B}[0m\r",
    "  \u{1B}[0m\u{1B}[38;5;8mctx:-- · \u{1B}[0m\u{1B}[38;5;2m5h:5%\u{1B}[0m\u{1B}[38;5;8m · \u{1B}[0m\u{1B}[38;5;2mwk:15%\u{1B}[0m\u{1B}[38;5;8m · \u{1B}[0m\u{1B}[38;5;2mfb:0%\u{1B}[0m\u{1B}[38;5;8m · \u{1B}[0m\u{1B}[38;5;6mHaiku 5.5\u{1B}[0m\r",
    "  \u{1B}[0m\u{1B}[2m\u{1B}[38;5;7m-- INSERT --\u{1B}[0m \u{1B}[0m\u{1B}[38;5;13m⏵⏵ accept edits on\u{1B}[0m\u{1B}[2m\u{1B}[38;5;7m · ← 1 agent\u{1B}[0m",
  ].joined(separator: "\n")

  /// Plan mode, vim INSERT. Plan mode switched the model to Sonnet.
  static let claudeCodeVimInsertPlan = [
    "  \u{1B}[0m\u{1B}[2m\u{1B}[38;5;7mAdvisor Tool (experimental) is on and may use…\u{1B}[0m\r",
    "\u{1B}[0m\u{1B}[38;5;7m──────────────────────────────────────────────────\u{1B}[0m\r",
    "❯\u{A0}\u{1B}[0m\u{1B}[2mTry \"fix typecheck errors\"\u{1B}[0m\r",
    "\u{1B}[0m\u{1B}[38;5;7m──────────────────────────────────────────────────\u{1B}[0m\r",
    "  \u{1B}[0m\u{1B}[1m\u{1B}[38;5;2mINSERT\u{1B}[0m\u{1B}[38;5;8m | \u{1B}[0m\u{1B}[38;5;3mharbour-sheets\u{1B}[0m\r",
    "  \u{1B}[0m\u{1B}[38;5;8mctx:-- · \u{1B}[0m\u{1B}[38;5;2m5h:5%\u{1B}[0m\u{1B}[38;5;8m · \u{1B}[0m\u{1B}[38;5;2mwk:15%\u{1B}[0m\u{1B}[38;5;8m · \u{1B}[0m\u{1B}[38;5;2mfb:0%\u{1B}[0m\u{1B}[38;5;8m · \u{1B}[0m\u{1B}[38;5;6mSonnet 5.5\u{1B}[0m\r",
    "  \u{1B}[0m\u{1B}[2m\u{1B}[38;5;7m-- INSERT --\u{1B}[0m \u{1B}[0m\u{1B}[38;5;14m⏸ plan mode on\u{1B}[0m\u{1B}[2m\u{1B}[38;5;7m · ← 1 agent\u{1B}[0m",
  ].joined(separator: "\n")

  /// Auto mode, vim INSERT.
  static let claudeCodeVimInsertAuto = [
    "  \u{1B}[0m\u{1B}[2m\u{1B}[38;5;7mAdvisor Tool (experimental) is on and may use…\u{1B}[0m\r",
    "\u{1B}[0m\u{1B}[38;5;7m──────────────────────────────────────────────────\u{1B}[0m\r",
    "❯\u{A0}\u{1B}[0m\u{1B}[2mTry \"fix typecheck errors\"\u{1B}[0m\r",
    "\u{1B}[0m\u{1B}[38;5;7m──────────────────────────────────────────────────\u{1B}[0m\r",
    "  \u{1B}[0m\u{1B}[1m\u{1B}[38;5;2mINSERT\u{1B}[0m\u{1B}[38;5;8m | \u{1B}[0m\u{1B}[38;5;3mharbour-sheets\u{1B}[0m\r",
    "  \u{1B}[0m\u{1B}[38;5;8mctx:-- · \u{1B}[0m\u{1B}[38;5;2m5h:5%\u{1B}[0m\u{1B}[38;5;8m · \u{1B}[0m\u{1B}[38;5;2mwk:15%\u{1B}[0m\u{1B}[38;5;8m · \u{1B}[0m\u{1B}[38;5;2mfb:0%\u{1B}[0m\u{1B}[38;5;8m · \u{1B}[0m\u{1B}[38;5;6mHaiku 5.5\u{1B}[0m\r",
    "  \u{1B}[0m\u{1B}[2m\u{1B}[38;5;7m-- INSERT --\u{1B}[0m \u{1B}[0m\u{1B}[38;5;11m⏵⏵ auto mode on\u{1B}[0m\u{1B}[2m\u{1B}[38;5;7m · ← 1 agent\u{1B}[0m",
  ].joined(separator: "\n")

  /// Manual mode, vim NORMAL: the row has no vim prefix.
  static let claudeCodeVimNormalManual = [
    "\r",
    "\u{1B}[0m\u{1B}[38;5;7m──────────────────────────────────────────────────\u{1B}[0m\r",
    "❯\u{A0}\u{1B}[0m\u{1B}[2mTry \"fix typecheck errors\"\u{1B}[0m\r",
    "\u{1B}[0m\u{1B}[38;5;7m──────────────────────────────────────────────────\u{1B}[0m\r",
    "  \u{1B}[0m\u{1B}[1m\u{1B}[38;5;6mNORMAL\u{1B}[0m\u{1B}[38;5;8m | \u{1B}[0m\u{1B}[38;5;3mharbour-sheets\u{1B}[0m\r",
    "  \u{1B}[0m\u{1B}[38;5;8mctx:-- · \u{1B}[0m\u{1B}[38;5;2m5h:5%\u{1B}[0m\u{1B}[38;5;8m · \u{1B}[0m\u{1B}[38;5;2mwk:15%\u{1B}[0m\u{1B}[38;5;8m · \u{1B}[0m\u{1B}[38;5;2mfb:0%\u{1B}[0m\u{1B}[38;5;8m · \u{1B}[0m\u{1B}[38;5;6mHaiku 5.5\u{1B}[0m\r",
    "  \u{1B}[0m\u{1B}[38;5;7m⏸ manual mode on\u{1B}[0m\u{1B}[2m\u{1B}[38;5;7m · ← 1 agent\u{1B}[0m",
  ].joined(separator: "\n")

  /// Manual mode, vim INSERT, at 38 columns, the width of a pane on the phone. Narrowed with
  /// `terminal session control --cols 38`. The suffix is cut to `· ←…`.
  static let claudeCodeVimInsertManualAt38 = [
    "\r",
    "\u{1B}[0m\u{1B}[38;5;7m──────────────────────────────────────\u{1B}[0m\r",
    "❯\u{A0}\u{1B}[0m\u{1B}[2mTry \"fix typecheck errors\"\u{1B}[0m\r",
    "\u{1B}[0m\u{1B}[38;5;7m──────────────────────────────────────\u{1B}[0m\r",
    "  \u{1B}[0m\u{1B}[1m\u{1B}[38;5;2mINSERT\u{1B}[0m\u{1B}[38;5;8m | \u{1B}[0m\u{1B}[38;5;3mharbour-sheets\u{1B}[0m\r",
    "  \u{1B}[0m\u{1B}[38;5;8mctx:-- · \u{1B}[0m\u{1B}[38;5;2m5h:5%\u{1B}[0m\u{1B}[38;5;8m · \u{1B}[0m\u{1B}[38;5;2mwk:15%\u{1B}[0m\u{1B}[38;5;8m · \u{1B}[0m\u{1B}[38;5;2mfb:0%\u{1B}[0m\u{1B}[38;5;8m ·…\u{1B}[0m\r",
    "  \u{1B}[0m\u{1B}[2m\u{1B}[38;5;7m-- INSERT -- \u{1B}[0m\u{1B}[38;5;7m⏸ manual mode on\u{1B}[0m\u{1B}[2m\u{1B}[38;5;7m · ←…\u{1B}[0m",
  ].joined(separator: "\n")

  /// Accept edits, vim INSERT, at 38 columns. The suffix is cut to a bare `·`.
  static let claudeCodeVimInsertAcceptEditsAt38 = [
    "\r",
    "\u{1B}[0m\u{1B}[38;5;7m──────────────────────────────────────\u{1B}[0m\r",
    "❯\u{A0}\u{1B}[0m\u{1B}[2mTry \"fix typecheck errors\"\u{1B}[0m\r",
    "\u{1B}[0m\u{1B}[38;5;7m──────────────────────────────────────\u{1B}[0m\r",
    "  \u{1B}[0m\u{1B}[1m\u{1B}[38;5;2mINSERT\u{1B}[0m\u{1B}[38;5;8m | \u{1B}[0m\u{1B}[38;5;3mharbour-sheets\u{1B}[0m\r",
    "  \u{1B}[0m\u{1B}[38;5;8mctx:-- · \u{1B}[0m\u{1B}[38;5;2m5h:5%\u{1B}[0m\u{1B}[38;5;8m · \u{1B}[0m\u{1B}[38;5;2mwk:15%\u{1B}[0m\u{1B}[38;5;8m · \u{1B}[0m\u{1B}[38;5;2mfb:0%\u{1B}[0m\u{1B}[38;5;8m ·…\u{1B}[0m\r",
    "  \u{1B}[0m\u{1B}[2m\u{1B}[38;5;7m-- INSERT -- \u{1B}[0m\u{1B}[38;5;13m⏵⏵ accept edits on\u{1B}[0m\u{1B}[2m\u{1B}[38;5;7m · \u{1B}[0m",
  ].joined(separator: "\n")

  /// Manual mode, vim INSERT, at 18 columns: the row keeps the marker and the glyph only.
  static let claudeCodeVimInsertManualAt18 = [
    "\r",
    "\u{1B}[0m\u{1B}[38;5;7m──────────────────\u{1B}[0m\r",
    "❯\u{A0}\u{1B}[0m\u{1B}[2mTry \"fix typech…\u{1B}[0m\r",
    "\u{1B}[0m\u{1B}[38;5;7m──────────────────\u{1B}[0m\r",
    "  \u{1B}[0m\u{1B}[1m\u{1B}[38;5;2mINSERT\u{1B}[0m\u{1B}[38;5;8m | \u{1B}[0m\u{1B}[38;5;3mharb…\u{1B}[0m\r",
    "  \u{1B}[0m\u{1B}[38;5;8mctx:-- · \u{1B}[0m\u{1B}[38;5;2m5h:5…\u{1B}[0m\r",
    "  \u{1B}[0m\u{1B}[2m\u{1B}[38;5;7m-- INSERT -- \u{1B}[0m\u{1B}[38;5;7m⏸\u{1B}[0m",
  ].joined(separator: "\n")

  /// Accept edits, vim INSERT, at 18 columns: `⏵⏵` is cut to one `⏵`.
  static let claudeCodeVimInsertAcceptEditsAt18 = [
    "\r",
    "\u{1B}[0m\u{1B}[38;5;7m──────────────────\u{1B}[0m\r",
    "❯\u{A0}\u{1B}[0m\u{1B}[2mTry \"fix typech…\u{1B}[0m\r",
    "\u{1B}[0m\u{1B}[38;5;7m──────────────────\u{1B}[0m\r",
    "  \u{1B}[0m\u{1B}[1m\u{1B}[38;5;2mINSERT\u{1B}[0m\u{1B}[38;5;8m | \u{1B}[0m\u{1B}[38;5;3mharb…\u{1B}[0m\r",
    "  \u{1B}[0m\u{1B}[38;5;8mctx:-- · \u{1B}[0m\u{1B}[38;5;2m5h:5…\u{1B}[0m\r",
    "  \u{1B}[0m\u{1B}[2m\u{1B}[38;5;7m-- INSERT -- \u{1B}[0m\u{1B}[38;5;13m⏵\u{1B}[0m",
  ].joined(separator: "\n")

  /// Manual mode, vim INSERT, at 17 columns: the row is the marker alone. 16 columns drew the
  /// same row.
  static let claudeCodeVimInsertManualAt17 = [
    "\r",
    "\u{1B}[0m\u{1B}[38;5;7m─────────────────\u{1B}[0m\r",
    "❯\u{A0}\u{1B}[0m\u{1B}[2mTry \"fix typec…\u{1B}[0m\r",
    "\u{1B}[0m\u{1B}[38;5;7m─────────────────\u{1B}[0m\r",
    "  \u{1B}[0m\u{1B}[1m\u{1B}[38;5;2mINSERT\u{1B}[0m\u{1B}[38;5;8m | \u{1B}[0m\u{1B}[38;5;3mhar…\u{1B}[0m\r",
    "  \u{1B}[0m\u{1B}[38;5;8mctx:-- · \u{1B}[0m\u{1B}[38;5;2m5h:…\u{1B}[0m\r",
    "  \u{1B}[0m\u{1B}[2m\u{1B}[38;5;7m-- INSERT --\u{1B}[0m",
  ].joined(separator: "\n")
}
