import Foundation
import Testing

@testable import DriverrCore

/// The Live Activity's Approve and Deny (#196): which card offers them, what they carry, and
/// how the card learns the prompt. The widget draws whatever `answers(of:at:)` returns, so
/// every rule is here.
@Suite("Live Activity answers")
struct BlockedPaneActivityAnswerTests {
  private let now = Date(timeIntervalSince1970: 1_000_000)
  private let hostID = UUID(uuidString: "00000000-0000-0000-0000-00000000D196")!
  private let prompt = PermissionPromptCard(paneWitness: "term-7", promptWitness: "toolu_01")

  private func escalated(
    count: Int = 1, prompt: PermissionPromptCard?, paneID: String = "w1:p2",
    confirmedAt: Date? = nil
  ) -> BlockedPaneActivityAttributes.ContentState {
    BlockedPaneActivityAttributes.ContentState(
      hosts: [
        BlockedPaneActivityAttributes.HostSummary(
          hostID: hostID, hostName: "workbox", counts: AgentStatusCounts(blocked: count))
      ],
      blocked: BlockedPaneActivityAttributes.BlockedPaneSummary(
        hostID: hostID, hostName: "workbox", paneID: paneID, paneTitle: "needs a decision",
        agentName: "Claude", prompt: prompt),
      lastConfirmedAt: confirmedAt ?? now)
  }

  // MARK: - Which card offers the buttons

  @Test("a lone blocked pane at a permission prompt offers Approve then Deny for that prompt")
  func aLonePermissionPromptOffersBoth() throws {
    let answers = try #require(
      BlockedPaneActivityRoute.answers(of: escalated(prompt: prompt), at: now))
    #expect(answers.map(\.answer) == [.approve, .deny])
    for answer in answers {
      #expect(answer.hostID == hostID)
      #expect(answer.paneID == "w1:p2")
      #expect(answer.card == prompt)
    }
  }

  /// An `AskUserQuestion`, a trust prompt or a sign-in has no card, because `y` does not
  /// answer it.
  @Test("a blocked pane with no permission prompt offers no buttons")
  func noPromptNoButtons() {
    #expect(BlockedPaneActivityRoute.answers(of: escalated(prompt: nil), at: now) == nil)
  }

  /// The card then opens the host's tree, and a button would have to guess a pane.
  @Test("several blocked panes offer no buttons, even when the named one has a prompt")
  func severalPanesNoButtons() {
    #expect(
      BlockedPaneActivityRoute.answers(of: escalated(count: 2, prompt: prompt), at: now) == nil)
  }

  @Test("a stale card offers no buttons")
  func aStaleCardOffersNone() {
    let state = escalated(prompt: prompt)
    #expect(BlockedPaneActivityRoute.answers(of: state, at: state.staleDate) == nil)
    #expect(
      BlockedPaneActivityRoute.answers(
        of: state, at: state.staleDate.addingTimeInterval(-1))?.count == 2)
  }

  @Test("a calm card offers no buttons")
  func aCalmCardOffersNone() {
    let calm = BlockedPaneActivityAttributes.ContentState(
      hosts: [
        BlockedPaneActivityAttributes.HostSummary(
          hostID: hostID, hostName: "workbox", counts: AgentStatusCounts(working: 1))
      ],
      lastConfirmedAt: now)
    #expect(BlockedPaneActivityRoute.answers(of: calm, at: now) == nil)
  }

  @Test("a lone pane with no id offers no buttons")
  func aPaneWithNoIDOffersNone() {
    #expect(
      BlockedPaneActivityRoute.answers(of: escalated(prompt: prompt, paneID: ""), at: now) == nil)
  }

  // MARK: - The payload

  @Test("the prompt round trips on the card")
  func thePromptRoundTrips() throws {
    let state = escalated(prompt: prompt)
    let decoded = try JSONDecoder().decode(
      BlockedPaneActivityAttributes.ContentState.self, from: JSONEncoder().encode(state))
    #expect(decoded.blocked?.prompt == prompt)
    #expect(decoded == state)
  }

  /// A card an earlier build wrote is still on the Lock Screen after an upgrade, and a state
  /// that will not decode is one the driver cannot see to end.
  @Test("a blocked pane written before prompts decodes with none")
  func anOldBlockedPaneDecodes() throws {
    let json = #"""
      {"hostID":"00000000-0000-0000-0000-00000000D196","hostName":"workbox",
      "paneID":"w1:p2","paneTitle":"needs a decision","agentName":"Claude"}
      """#
    let blocked = try JSONDecoder().decode(
      BlockedPaneActivityAttributes.BlockedPaneSummary.self, from: Data(json.utf8))
    #expect(blocked.paneID == "w1:p2")
    #expect(blocked.prompt == nil)
  }

  // MARK: - The reconciler copies the card

  private func blockedPane(_ id: String) -> Pane {
    Pane(
      id: id, tabID: "t1", workspaceID: "w1", title: "needs a decision",
      agent: Agent(name: "Claude", status: .blocked))
  }

  private func requested(_ actions: [LiveActivityAction])
    -> BlockedPaneActivityAttributes.ContentState?
  {
    for action in actions { if case .request(let state) = action { return state } }
    return nil
  }

  @Test("the named pane's prompt reaches the card")
  func theNamedPanesPromptReachesTheCard() throws {
    let seen = HostActivityObservation(
      hostID: hostID, hostName: "workbox", isConnected: true,
      blockedPanes: [blockedPane("w1:p2")], counts: AgentStatusCounts(blocked: 1),
      observedAt: now, promptCards: ["w1:p2": prompt])
    let state = try #require(
      requested(
        BlockedPaneActivityPlan.reconcile(
          observations: [seen], scope: .everyConnectedHost, existing: [],
          preferences: LiveActivityPreferences(), canRequest: true, now: now)))
    #expect(state.blocked?.prompt == prompt)
  }

  /// A card read for another pane must never put buttons under this one.
  @Test("another pane's prompt does not reach the card")
  func anotherPanesPromptStaysOff() throws {
    let seen = HostActivityObservation(
      hostID: hostID, hostName: "workbox", isConnected: true,
      blockedPanes: [blockedPane("w1:p2")], counts: AgentStatusCounts(blocked: 1),
      observedAt: now, promptCards: ["w9:p9": prompt])
    let state = try #require(
      requested(
        BlockedPaneActivityPlan.reconcile(
          observations: [seen], scope: .everyConnectedHost, existing: [],
          preferences: LiveActivityPreferences(), canRequest: true, now: now)))
    #expect(state.blocked?.paneID == "w1:p2")
    #expect(state.blocked?.prompt == nil)
  }

  /// The probe lands after the pane first blocks, so the card must be rewritten for it.
  @Test("a prompt that lands later updates a standing card")
  func aLatePromptUpdatesTheCard() {
    let standing = escalated(prompt: nil)
    #expect(
      BlockedPaneActivityPlan.shouldUpdate(
        existing: standing, desired: escalated(prompt: prompt), now: now))
  }

  // MARK: - A pass that read no prompts

  private func witnessed(_ id: String, terminal: String) -> Pane {
    Pane(
      id: id, tabID: "t1", workspaceID: "w1", title: "needs a decision",
      agent: Agent(name: "Claude", status: .blocked), terminalID: terminal)
  }

  private func updated(_ actions: [LiveActivityAction])
    -> BlockedPaneActivityAttributes.ContentState?
  {
    for action in actions { if case .update(_, let state) = action { return state } }
    return nil
  }

  /// The card a pass with `promptCards` writes over a standing card with `prompt` on
  /// `w1:p2`, or the standing state when the pass writes nothing.
  private func pass(
    over prompt: PermissionPromptCard?, seeing pane: Pane,
    promptCards: [String: PermissionPromptCard]?, hostID: UUID? = nil
  ) -> BlockedPaneActivityAttributes.ContentState {
    let standing = escalated(prompt: prompt)
    let seen = HostActivityObservation(
      hostID: hostID ?? self.hostID, hostName: "workbox", isConnected: true,
      blockedPanes: [pane], counts: AgentStatusCounts(blocked: 1), observedAt: now,
      promptCards: promptCards)
    let actions = BlockedPaneActivityPlan.reconcile(
      observations: [seen], scope: .oneHost(hostID ?? self.hostID),
      existing: [ExistingLiveActivity(activityID: hostID ?? self.hostID, state: standing)],
      preferences: LiveActivityPreferences(), canRequest: false, now: now)
    return updated(actions) ?? standing
  }

  /// A background watch reads the tree and no prompt. Without the carry, each of its passes
  /// would take the buttons off and the next foreground pass would put them back.
  @Test("a pass that read no prompts keeps the card's prompt for the same pane")
  func aPassThatReadNoneKeepsThePrompt() {
    let state = pass(
      over: prompt, seeing: witnessed("w1:p2", terminal: "term-7"), promptCards: nil)
    #expect(state.blocked?.prompt == prompt)
  }

  /// herdr reuses positional pane ids, so the same id on another witness is another
  /// conversation.
  @Test("the carry stops when the pane's witness changed")
  func theCarryChecksTheWitness() {
    let state = pass(
      over: prompt, seeing: witnessed("w1:p2", terminal: "term-8"), promptCards: nil)
    #expect(state.blocked?.paneID == "w1:p2")
    #expect(state.blocked?.prompt == nil)
  }

  @Test("the carry stops when the card names another pane")
  func theCarryChecksThePane() {
    let state = pass(
      over: prompt, seeing: witnessed("w1:p3", terminal: "term-7"), promptCards: nil)
    #expect(state.blocked?.paneID == "w1:p3")
    #expect(state.blocked?.prompt == nil)
  }

  /// A pass that read the prompts says what it found, and finding none takes the buttons off.
  @Test("a pass that read the prompts and found none clears the card's prompt")
  func aPassThatReadNoneFoundClears() {
    let state = pass(
      over: prompt, seeing: witnessed("w1:p2", terminal: "term-7"), promptCards: [:])
    #expect(state.blocked?.prompt == nil)
  }

  // MARK: - The intent's parameters

  @Test("an intent's strings name one answer to one card")
  func theRequestReadsItsStrings() throws {
    let request = try #require(
      PermissionPromptAnswerRequest(
        hostID: hostID.uuidString, paneID: "w1:p2", paneWitness: "term-7",
        promptWitness: "toolu_01", answer: "deny"))
    #expect(
      request
        == PermissionPromptAnswerRequest(
          hostID: hostID, paneID: "w1:p2", card: prompt, answer: .deny))
  }

  @Test("an intent missing any string, or naming an unknown answer, is no request")
  func anIncompleteRequestIsNone() {
    let host = hostID.uuidString
    #expect(
      PermissionPromptAnswerRequest(
        hostID: nil, paneID: "w1:p2", paneWitness: "t", promptWitness: "p", answer: "approve")
        == nil)
    #expect(
      PermissionPromptAnswerRequest(
        hostID: "not-a-uuid", paneID: "w1:p2", paneWitness: "t", promptWitness: "p",
        answer: "approve") == nil)
    #expect(
      PermissionPromptAnswerRequest(
        hostID: host, paneID: "", paneWitness: "t", promptWitness: "p", answer: "approve")
        == nil)
    #expect(
      PermissionPromptAnswerRequest(
        hostID: host, paneID: "w1:p2", paneWitness: "", promptWitness: "p", answer: "approve")
        == nil)
    #expect(
      PermissionPromptAnswerRequest(
        hostID: host, paneID: "w1:p2", paneWitness: "t", promptWitness: nil, answer: "approve")
        == nil)
    #expect(
      PermissionPromptAnswerRequest(
        hostID: host, paneID: "w1:p2", paneWitness: "t", promptWitness: "p", answer: "always")
        == nil)
  }
}
