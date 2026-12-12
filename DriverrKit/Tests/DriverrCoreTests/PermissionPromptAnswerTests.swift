import DriverrCore
import Foundation
import Testing

/// When a blocked pane's notification offers Approve and Deny, and whether a tap on one may
/// still send. The rule is the chat's own (`Transcript.questionCall`, `pendingNotice`), so
/// these cases mirror what the chat would draw.
@Suite("PermissionPromptCard")
struct PermissionPromptAnswerTests {
  // MARK: - Fixtures

  private func pane(
    status: AgentStatus = .blocked,
    kind: String = "claude",
    blockedKind: AgentBlockedKind? = nil,
    terminalID: String? = "term_w1p2"
  ) -> Pane {
    Pane(
      id: "w1:p2", tabID: "w1:t1", workspaceID: "w1", title: "needs a decision",
      agent: Agent(name: "Claude", kind: kind, status: status, blockedKind: blockedKind),
      terminalID: terminalID, directory: "~/dev/driverr")
  }

  private func bash(_ id: String? = "toolu_1", target: String = "cargo test") -> ToolCall {
    ToolCall(name: "Bash", target: target, outcome: .pending, callID: id)
  }

  private func transcript(_ calls: [ToolCall]) -> Transcript {
    Transcript(
      turns: [
        TranscriptTurn(id: "1", speech: .human("run the tests")),
        TranscriptTurn(id: "2", speech: .tools(ToolRun(calls: calls))),
      ],
      window: .none)
  }

  private func screen(_ text: String) -> PaneScreen {
    PaneScreen.sanitised(text, lines: PaneScreen.maximumLines)
  }

  /// Claude Code's own permission prompt, which `PaneQuestionScreen` does not read as a
  /// question, so the chat offers Approve and Deny over it.
  private var permissionScreen: PaneScreen { screen(PaneQuestionScreenFixture.permission) }

  private var expectedCard: PermissionPromptCard {
    PermissionPromptCard(paneWitness: "term_w1p2", promptWitness: "toolu_1")
  }

  // MARK: - When the card offers Approve and Deny

  @Test("a blocked pane waiting on a tool call gets a card naming the pane and the call")
  func permissionPromptGetsACard() {
    let card = PermissionPromptCard.card(
      pane: pane(), transcript: transcript([bash()]), screen: permissionScreen)
    #expect(card == expectedCard)
    #expect(PermissionPromptCard.notificationCategoryID(for: card) == "blockedPane.permission")
  }

  @Test("herdr-core's permission kind is a permission prompt too")
  func corePermissionKindGetsACard() {
    let card = PermissionPromptCard.card(
      pane: pane(blockedKind: .permission), transcript: transcript([bash()]),
      screen: permissionScreen)
    #expect(card == expectedCard)
  }

  @Test("a call with no id is witnessed by its name and target")
  func callWithNoIDFallsBackToNameAndTarget() throws {
    let card = try #require(
      PermissionPromptCard.card(
        pane: pane(), transcript: transcript([bash(nil)]), screen: permissionScreen))
    #expect(card.promptWitness == bash(nil).promptWitness)
    #expect(card.promptWitness != bash(nil, target: "rm -rf build").promptWitness)
  }

  @Test("no card, and no category, for anything the chat does not answer with y and n",
    arguments: [
      ("a question", AgentBlockedKind.question),
      ("a sign-in", AgentBlockedKind.auth),
    ])
  func coreQuestionOrSignInGetsNoCard(_ label: String, kind: AgentBlockedKind) {
    let card = PermissionPromptCard.card(
      pane: pane(blockedKind: kind), transcript: transcript([bash()]), screen: permissionScreen)
    #expect(card == nil, "\(label) got Approve and Deny")
    #expect(PermissionPromptCard.notificationCategoryID(for: card) == nil)
  }

  @Test("an AskUserQuestion in the transcript gets no card")
  func askUserQuestionGetsNoCard() {
    let asked = ToolCall(
      name: "AskUserQuestion", outcome: .pending,
      questions: [PendingQuestion(question: "Pick a fruit", options: ["Apple", "Banana"])],
      callID: "toolu_9")
    #expect(
      PermissionPromptCard.card(pane: pane(), transcript: transcript([asked]), screen: nil) == nil)
  }

  /// Claude Code can hold a pending `AskUserQuestion` back from its file until answered, so
  /// the picker on the screen is all there is, and it outranks the transcript's last call.
  @Test("a picker on the screen outranks the transcript's call, and gets no card")
  func screenPickerGetsNoCard() {
    let card = PermissionPromptCard.card(
      pane: pane(), transcript: transcript([bash()]),
      screen: screen(PaneQuestionScreenFixture.singleSelect))
    #expect(card == nil)
  }

  @Test("a failed screen read gets no card, because what the chat offers is unknown")
  func noScreenGetsNoCard() {
    #expect(
      PermissionPromptCard.card(pane: pane(), transcript: transcript([bash()]), screen: nil)
        == nil)
  }

  @Test("a pane that is not blocked gets no card", arguments: [AgentStatus.working, .idle, .done])
  func unblockedPaneGetsNoCard(_ status: AgentStatus) {
    #expect(
      PermissionPromptCard.card(
        pane: pane(status: status), transcript: transcript([bash()]), screen: permissionScreen)
        == nil)
  }

  @Test("no transcript, or no pending call, gets no card")
  func nothingPendingGetsNoCard() {
    let answered = ToolCall(name: "Bash", target: "cargo test", outcome: .succeeded)
    #expect(PermissionPromptCard.card(pane: pane(), transcript: nil, screen: permissionScreen) == nil)
    #expect(
      PermissionPromptCard.card(
        pane: pane(), transcript: transcript([answered]), screen: permissionScreen) == nil)
  }

  @Test("a pane with no witness gets no card, because nothing could check the tap")
  func noWitnessGetsNoCard() {
    let unwitnessed = Pane(
      id: "w1:p2", tabID: "w1:t1", workspaceID: "w1", title: "needs a decision",
      agent: Agent(name: "Claude", kind: "claude", status: .blocked))
    #expect(
      PermissionPromptCard.card(
        pane: unwitnessed, transcript: transcript([bash()]), screen: permissionScreen) == nil)
  }

  // MARK: - The answer keys

  @Test("Approve sends y and Deny sends n, the chat chips' own keys")
  func answerKeys() {
    #expect(PermissionAnswer.approve.key == .yes)
    #expect(PermissionAnswer.deny.key == .no)
    #expect(PermissionAnswer.approve.title == PaneComposerCopy.approve)
    #expect(PermissionAnswer.deny.title == PaneComposerCopy.deny)
    let chips = bash().replyChipGroups.flatMap(\.chips)
    #expect(chips.map(\.action) == PermissionAnswer.allCases.map { .key($0.key) })
  }

  @Test("each answer round-trips through its action id, and no other action is an answer")
  func actionIDs() {
    for answer in PermissionAnswer.allCases {
      #expect(PermissionAnswer(actionID: answer.actionID) == answer)
    }
    #expect(PermissionAnswer(actionID: LimitResetReminder.continueActionID) == nil)
    #expect(PermissionAnswer(actionID: "com.apple.UNNotificationDefaultActionIdentifier") == nil)
    #expect(Set(PermissionAnswer.allCases.map(\.actionID)).count == 2)
  }

  // MARK: - The re-check at send time

  @Test("the same prompt on the same pane sends the answer's key", arguments: PermissionAnswer.allCases)
  func samePromptSends(_ answer: PermissionAnswer) {
    let verdict = expectedCard.verdict(
      for: answer, pane: pane(), transcript: transcript([bash()]), screen: permissionScreen)
    #expect(verdict == .send(answer.key))
  }

  @Test("a pane that has gone refuses")
  func gonePaneRefuses() {
    let verdict = expectedCard.verdict(
      for: .approve, pane: nil, transcript: transcript([bash()]), screen: permissionScreen)
    #expect(verdict == .refuse(.promptNoLongerWaiting))
  }

  @Test("a pane id now held by another pane refuses")
  func rebuiltPaneRefuses() {
    let verdict = expectedCard.verdict(
      for: .approve, pane: pane(terminalID: "term_after_rebuild"),
      transcript: transcript([bash()]), screen: permissionScreen)
    #expect(verdict == .refuse(.promptNoLongerWaiting))
  }

  @Test("a pane that is no longer blocked refuses")
  func unblockedPaneRefuses() {
    let verdict = expectedCard.verdict(
      for: .approve, pane: pane(status: .working), transcript: transcript([bash()]),
      screen: permissionScreen)
    #expect(verdict == .refuse(.promptNoLongerWaiting))
  }

  @Test("a different prompt on the same pane refuses")
  func differentPromptRefuses() {
    let verdict = expectedCard.verdict(
      for: .approve, pane: pane(), transcript: transcript([bash("toolu_2", target: "rm -rf build")]),
      screen: permissionScreen)
    #expect(verdict == .refuse(.promptNoLongerWaiting))
  }

  @Test("a call that is no longer a permission prompt refuses")
  func questionNowRefuses() {
    let verdict = expectedCard.verdict(
      for: .deny, pane: pane(), transcript: transcript([bash()]),
      screen: screen(PaneQuestionScreenFixture.singleSelect))
    #expect(verdict == .refuse(.promptNoLongerWaiting))
  }

  @Test("a failed screen read at send time refuses")
  func noScreenRefuses() {
    let verdict = expectedCard.verdict(
      for: .approve, pane: pane(), transcript: transcript([bash()]), screen: nil)
    #expect(verdict == .refuse(.promptNoLongerWaiting))
  }

  @Test("the refusal says nothing was sent and offers no Retry")
  func refusalCopy() {
    let error = AppError.promptNoLongerWaiting
    #expect(error.errorDescription?.contains("nothing was sent") == true)
    #expect(!error.isRetryable)
  }

  @Test("a card survives the trip through a notification's payload")
  func cardRoundTrips() throws {
    let data = try JSONEncoder().encode(expectedCard)
    #expect(try JSONDecoder().decode(PermissionPromptCard.self, from: data) == expectedCard)
  }
}
