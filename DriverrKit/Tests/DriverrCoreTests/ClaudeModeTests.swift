import Foundation
import Testing

@testable import DriverrCore

/// Claude Code's mode, read off the footer under its composer (#166), against real captures
/// from three transports and two Claude Code versions.
@Suite("Claude mode from the screen")
struct ClaudeModeTests {
  private func mode(_ ansi: String) -> ClaudeMode? {
    ClaudeMode(screen: PaneScreen.sanitised(ansi, lines: PaneScreen.maximumLines))
  }

  @Test("each mode of the cycle, on the herdr TUI")
  func herdrTUI() {
    #expect(mode(PaneScreenFixture.claudeCodeManualOnTUI) == .manual)
    #expect(mode(PaneScreenFixture.claudeCodeAcceptEditsOnTUI) == .acceptEdits)
    #expect(mode(PaneScreenFixture.claudeCodePlanOnTUI) == .plan)
    #expect(mode(PaneScreenFixture.claudeCodeAutoOnTUI) == .auto)
  }

  /// Claude Code 2.1.330 and later open the mode row with `-- INSERT --` while vim editor mode
  /// is in INSERT. The mode's words are unchanged after it.
  @Test("each mode of the cycle under vim INSERT, 2.1.335")
  func vimInsert() {
    #expect(mode(PaneScreenFixture.claudeCodeVimInsertManual) == .manual)
    #expect(mode(PaneScreenFixture.claudeCodeVimInsertAcceptEdits) == .acceptEdits)
    #expect(mode(PaneScreenFixture.claudeCodeVimInsertPlan) == .plan)
    #expect(mode(PaneScreenFixture.claudeCodeVimInsertAuto) == .auto)
    #expect(mode(PaneScreenFixture.claudeCodeVimNormalManual) == .manual)
  }

  /// At the phone's pane width the suffix after the name is cut, and the marker is still there.
  @Test("vim INSERT at the phone's width, 2.1.335")
  func vimInsertAtPhoneWidth() {
    #expect(mode(PaneScreenFixture.claudeCodeVimInsertManualAt38) == .manual)
    #expect(mode(PaneScreenFixture.claudeCodeVimInsertAcceptEditsAt38) == .acceptEdits)
    #expect(ClaudeMode.modeRowName("  -- INSERT -- ⏸ manual mode on · ←…") == .some(.manual))
    #expect(ClaudeMode.modeRowName("  -- INSERT -- ⏵⏵ accept edits on · ") == .some(.acceptEdits))
  }

  /// Narrower than the phone, the marker takes the room the mode's name needs. A glyph with no
  /// name, or the marker alone, is no answer: the mode is on screen but cut off.
  @Test("vim INSERT in a pane too narrow to name the mode, 2.1.335")
  func vimInsertTooNarrow() {
    #expect(mode(PaneScreenFixture.claudeCodeVimInsertManualAt18) == nil)
    #expect(mode(PaneScreenFixture.claudeCodeVimInsertAcceptEditsAt18) == nil)
    #expect(mode(PaneScreenFixture.claudeCodeVimInsertManualAt17) == nil)
  }

  /// The row itself, so the manual case cannot pass through the no-mode-row default. VISUAL
  /// was seen on 2.1.335 with no `· ← 1 agent` after the name.
  @Test("a vim prefix before the glyph still names the mode")
  func vimPrefixRow() {
    #expect(ClaudeMode.modeRowName("  -- INSERT -- ⏸ manual mode on · ← 1 agent") == .some(.manual))
    #expect(ClaudeMode.modeRowName("  -- INSERT -- ⏵⏵ accept edits on · ← 1 agent") == .some(.acceptEdits))
    #expect(ClaudeMode.modeRowName("  -- INSERT -- ⏸ plan mode on · ← 1 agent") == .some(.plan))
    #expect(ClaudeMode.modeRowName("  -- INSERT -- ⏵⏵ auto mode on · ← 1 agent") == .some(.auto))
    #expect(ClaudeMode.modeRowName("  -- VISUAL -- ⏸ manual mode on") == .some(.manual))
    #expect(ClaudeMode.modeRowName("  -- VISUAL LINE -- ⏸ plan mode on") == .some(.plan))
    // Dashes around something that is not a marker word leave the row as it is.
    #expect(ClaudeMode.modeRowName("  -- note -- ⏸ plan mode on") == nil)
    // A marker means a Claude Code that always names the mode, so whatever follows it in
    // place of a glyph is no answer, never "not the mode row".
    #expect(ClaudeMode.modeRowName("  -- INSERT -- Press Ctrl-C again to exit") == .some(nil))
  }

  @Test("a herdr-core terminal, which carries no styling")
  func core() {
    #expect(mode(PaneScreenFixture.claudeCodeManualOnCore) == .manual)
    #expect(mode(PaneScreenFixture.claudeCodePlanOnCore) == .plan)
  }

  @Test("tmux, whose colours are the 30s and 90s")
  func tmux() {
    #expect(mode(PaneScreenFixture.claudeCodeAcceptEditsOnTmux) == .acceptEdits)
    #expect(mode(PaneScreenFixture.claudeCodeAutoOnTmux) == .auto)
  }

  /// The status-change trigger reads as work starts, so the row must be there while Claude
  /// works, or every working pane would read as manual.
  @Test("the mode row stays while Claude works")
  func whileWorking() {
    #expect(mode(PaneScreenFixture.claudeCodeManualWhileWorking) == .manual)
    let edits = PaneScreenFixture.claudeCodeManualWhileWorking.replacingOccurrences(
      of: "⏸ manual mode on", with: "⏵⏵ accept edits on")
    #expect(mode(edits) == .acceptEdits)
  }

  /// 2.1.241 at the phone's width cut the hint to `(shift+tab to  · `, and a wide pane had a
  /// `/rc` row under the mode row. Both still name the mode.
  @Test("an older Claude Code, with a cut hint and a row under the mode")
  func olderVersion() {
    #expect(mode(PaneScreenFixture.claudeCodeAssistantMessage) == .auto)
    #expect(mode(PaneScreenFixture.claudeCodeSentUserTurns) == .auto)
    #expect(mode(PaneScreenFixture.claudeCodeComposerText) == .auto)
    #expect(mode(PaneScreenFixture.claudeCodeFreshSession) == .auto)
  }

  /// At 18 columns the row loses its `on`. A whole name still counts and a cut one does not.
  @Test("a row cut by a narrow pane names a mode only while its name is whole")
  func cutRow() {
    #expect(mode(PaneScreenFixture.claudeCodeManualAt18) == .manual)
    #expect(mode(PaneScreenFixture.claudeCodeAcceptEditsAt18) == nil)
  }

  private static let rule = String(repeating: "─", count: 30)

  /// A conversation can quote the footer. Only rows under the composer count.
  @Test("the words above the composer are not the footer")
  func conversationIsNotTheFooter() {
    let screen = [
      "⏺ The footer now says",
      "  ⏸ plan mode on (shift+tab to cycle)",
      Self.rule,
      "❯\u{A0}",
      Self.rule,
      "  ⏸ manual mode on · ← 1 agent",
    ].joined(separator: "\n")
    #expect(mode(screen) == .manual)

    // The same quote over a footer with no mode row: the older manual mode, not plan.
    let older = [
      "  ⏸ plan mode on (shift+tab to cycle)",
      Self.rule,
      "❯\u{A0}",
      Self.rule,
      "  ? for shortcuts",
    ].joined(separator: "\n")
    #expect(mode(older) == .manual)
  }

  /// Manual is an answer, so it needs the composer. A permission prompt or a blank screen
  /// says nothing.
  @Test("no composer is no answer, whatever the footer says")
  func noComposer() {
    #expect(mode("") == nil)
    let prompt = [
      Self.rule,
      " Bash command",
      "   rm -rf build",
      " Do you want to proceed?",
      " ❯ 1. Yes",
      "   2. No",
      "",
      " Esc to cancel",
    ].joined(separator: "\n")
    #expect(mode(prompt) == nil)
    // A rule pair with something other than the composer between them.
    let box = [Self.rule, "  ⏸ plan mode on", Self.rule, "  ⏸ plan mode on"]
      .joined(separator: "\n")
    #expect(mode(box) == nil)
  }

  @Test("a multi-line draft is still the composer")
  func multiLineDraft() {
    let screen = [
      Self.rule, "❯\u{A0}first line", "  second line", Self.rule, "  ⏵⏵ auto mode on",
    ].joined(separator: "\n")
    #expect(mode(screen) == .auto)
  }

  /// The cycle is the user's, so a mode this build has never seen is named in its own words.
  @Test("an unknown mode keeps the footer's name")
  func unknownMode() {
    let screen = [Self.rule, "❯\u{A0}", Self.rule, "  ⏵⏵ focus mode on (shift+tab to cycle)"]
      .joined(separator: "\n")
    #expect(mode(screen) == .other("focus mode"))
    #expect(ClaudeMode.other("focus mode").label == "Focus mode")
    #expect(ClaudeMode.other("focus mode").spokenName == "Focus mode")
    let bypass = [Self.rule, "❯\u{A0}", Self.rule, "  ⏵⏵ bypass permissions on"]
      .joined(separator: "\n")
    #expect(mode(bypass) == .bypassPermissions)
  }

  /// A row that carries a mode glyph says a mode is on screen. When it cannot be read, the
  /// answer is unknown, never manual.
  @Test("a mode glyph that does not parse is no answer, not manual")
  func unreadGlyphIsNoAnswer() {
    let prefixed = [Self.rule, "❯\u{A0}", Self.rule, "  [x] ⏸ manual mode on"]
      .joined(separator: "\n")
    #expect(mode(prefixed) == nil)
    let bare = [Self.rule, "❯\u{A0}", Self.rule, "  ⏵⏵"].joined(separator: "\n")
    #expect(mode(bare) == nil)
  }

  /// A row above the mode row that carries a glyph does not hide the mode row's answer.
  @Test("a named mode wins over an unread glyph row above it")
  func namedModeWinsOverUnreadGlyph() {
    let screen = [
      Self.rule, "❯\u{A0}", Self.rule, "  build ⏸ paused", "  ⏵⏵ accept edits on",
    ].joined(separator: "\n")
    #expect(mode(screen) == .acceptEdits)
  }

  /// Other footer rows open with a symbol too.
  @Test("a notice under the composer is not a mode row")
  func noticeIsNotAMode() {
    let screen = [Self.rule, "❯\u{A0}", Self.rule, "  ✔ Update installed · Restart to update"]
      .joined(separator: "\n")
    #expect(mode(screen) == .manual)
  }

  @Test("every mode has words and a spoken name, manual included")
  func words() {
    #expect(ClaudeMode.manual.label == "Manual")
    #expect(ClaudeMode.manual.spokenName == "Manual mode")
    #expect(ClaudeMode.acceptEdits.label == "Edits")
    #expect(ClaudeMode.acceptEdits.spokenName == "Accept edits")
    #expect(ClaudeMode.plan.spokenName == "Plan mode")
  }
}
