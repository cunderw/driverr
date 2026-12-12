import Foundation

/// An answer to a permission prompt given from outside the chat: a notification's Approve or
/// Deny action.
///
/// Each answer is the key the chat's own chip sends (`ToolCall.replyChipGroups`), so the two
/// cannot type different things.
public enum PermissionAnswer: String, CaseIterable, Hashable, Sendable {
  case approve
  case deny

  /// The key the chat's chip of the same name sends.
  public var key: PaneKey {
    switch self {
    case .approve: .yes
    case .deny: .no
    }
  }

  /// The action's title: the chat chip's own word.
  public var title: String {
    switch self {
    case .approve: PaneComposerCopy.approve
    case .deny: PaneComposerCopy.deny
    }
  }

  /// The notification action's identifier.
  public var actionID: String { "blockedPane.permission.\(rawValue)" }

  /// The answer a notification action names, or `nil` for any other action.
  public init?(actionID: String) {
    guard let answer = Self.allCases.first(where: { $0.actionID == actionID }) else { return nil }
    self = answer
  }
}

/// What a notification about a blocked pane remembers of the permission prompt it shows, so
/// an answer given later reaches that prompt and no other.
///
/// **The chat's rule decides, not a second one.** A card exists only when
/// `Transcript.questionCall(in:screen:agentStatus:)` and `ToolCall.pendingNotice` offer the
/// chat exactly the Approve/Deny pair. An `AskUserQuestion`, a picker read off the screen, a
/// trust prompt, and a pane herdr-core reports blocked on a question or a sign-in get no card,
/// because `y` does not answer them.
///
/// Two witnesses, because each misses a case the other catches:
/// - `paneWitness` is `Pane.sessionWitness`. herdr reuses positional pane ids, so the id
///   alone can name another conversation after a rebuild.
/// - `promptWitness` names the call. The same pane can go blocked, working and blocked again
///   between the card and the tap, and the second prompt is not the one the reader saw.
public struct PermissionPromptCard: Codable, Hashable, Sendable {
  /// The notification category whose actions are Approve and Deny.
  public static let categoryID = "blockedPane.permission"

  public let paneWitness: String
  public let promptWitness: String

  public init(paneWitness: String, promptWitness: String) {
    self.paneWitness = paneWitness
    self.promptWitness = promptWitness
  }

  /// The card for `pane` as the chat would draw it now, or `nil` when the chat would not
  /// offer exactly Approve and Deny.
  ///
  /// `screen` is a fresh read of the pane. The chat reads the screen whenever
  /// `PaneQuestionScreen.watches(agent:pendingCall:)` says so, and a picker there outranks the
  /// transcript's call. So when the rule watches and `screen` is `nil` (the read failed), what
  /// the chat offers is unknown, and there is no card. Claude Code can also hold a pending
  /// `AskUserQuestion` back from its session file until it is answered, which leaves the
  /// screen as the only place the question shows.
  public static func card(pane: Pane, transcript: Transcript?, screen: PaneScreen?)
    -> PermissionPromptCard?
  {
    guard let paneWitness = pane.sessionWitness,
      let call = permissionCall(pane: pane, transcript: transcript, screen: screen)
    else { return nil }
    return PermissionPromptCard(paneWitness: paneWitness, promptWitness: call.promptWitness)
  }

  /// The call the chat would offer Approve and Deny for, or `nil`.
  ///
  /// The same inputs `PaneChatView.pendingGroups` reads: the pane's own agent status and
  /// blocked kind, the transcript's pending call, and the screen only while the rule watches.
  private static func permissionCall(pane: Pane, transcript: Transcript?, screen: PaneScreen?)
    -> ToolCall?
  {
    guard let agent = pane.agent else { return nil }
    let watches = PaneQuestionScreen.watches(
      agent: agent, pendingCall: transcript?.pendingToolCall)
    if watches, screen == nil { return nil }
    guard
      let call = Transcript.questionCall(
        in: transcript, screen: watches ? screen : nil, agentStatus: agent.status)
    else { return nil }
    let groups = call.pendingNotice(agentStatus: agent.status, blockedKind: agent.blockedKind)
      .groups
    let pair = PermissionAnswer.allCases.map { ReplyChip.Action.key($0.key) }
    guard groups.count == 1, groups[0].chips.map(\.action) == pair else { return nil }
    return call
  }

  /// What a notification's answer does, decided again on fresh reads just before it is sent.
  ///
  /// It sends `answer`'s key only when the pane still has the card's witness and the chat
  /// would still offer Approve and Deny on the same call. Anything else refuses, with nothing
  /// sent: a pane that has gone or been replaced, a pane no longer blocked, a different
  /// prompt, or a call that is no longer a permission prompt.
  public func verdict(
    for answer: PermissionAnswer, pane: Pane?, transcript: Transcript?, screen: PaneScreen?
  ) -> Verdict {
    guard let pane,
      let now = Self.card(pane: pane, transcript: transcript, screen: screen),
      now == self
    else { return .refuse(.promptNoLongerWaiting) }
    return .send(answer.key)
  }

  /// What `verdict(for:pane:transcript:screen:)` decided.
  public enum Verdict: Hashable, Sendable {
    case send(PaneKey)
    case refuse(AppError)
  }

  /// The category a blocked pane's notification carries: Approve and Deny for a card, none
  /// otherwise.
  public static func notificationCategoryID(for card: PermissionPromptCard?) -> String? {
    card == nil ? nil : categoryID
  }
}

extension ToolCall {
  /// What tells this call from the next prompt on the same pane: the agent's own id, or its
  /// name and target when the record carried none.
  public var promptWitness: String {
    if let callID, !callID.isEmpty { return callID }
    return "\(name)\u{1F}\(target ?? "")"
  }
}

/// One answer to one card's prompt, as a surface outside the app hands it over: the Live
/// Activity's Approve or Deny (`AnswerPermissionPromptIntent`).
public struct PermissionPromptAnswerRequest: Hashable, Sendable {
  public let hostID: UUID
  public let paneID: String
  public let card: PermissionPromptCard
  public let answer: PermissionAnswer

  public init(hostID: UUID, paneID: String, card: PermissionPromptCard, answer: PermissionAnswer) {
    self.hostID = hostID
    self.paneID = paneID
    self.card = card
    self.answer = answer
  }

  /// The request an intent's string parameters name, or `nil` when any is missing or this
  /// build does not understand it. An intent can outlive the build that drew its button.
  public init?(
    hostID: String?, paneID: String?, paneWitness: String?, promptWitness: String?,
    answer: String?
  ) {
    guard let hostID = hostID.flatMap(UUID.init(uuidString:)),
      let paneID, !paneID.isEmpty,
      let paneWitness, !paneWitness.isEmpty,
      let promptWitness, !promptWitness.isEmpty,
      let answer = answer.flatMap(PermissionAnswer.init(rawValue:))
    else { return nil }
    self.init(
      hostID: hostID, paneID: paneID,
      card: PermissionPromptCard(paneWitness: paneWitness, promptWitness: promptWitness),
      answer: answer)
  }
}
