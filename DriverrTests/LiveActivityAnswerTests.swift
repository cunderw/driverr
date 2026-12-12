import AppIntents
import DriverrCore
import Foundation
import Testing

@testable import Driverr

/// The Live Activity's Approve and Deny, on the app's side (#196): the intent reaches the
/// presenter on the notification's path, both bundles list it, and each blocked pane is read
/// once.
///
/// Which card draws the buttons is `BlockedPaneActivityAnswerTests`' in the kit. A real tap on
/// the card needs a device.
// Serialized: several tests swap the intent's process-wide handler.
@MainActor
@Suite("Live Activity answers", .serialized)
struct LiveActivityAnswerTests {
  private let hostID = UUID(uuidString: "00000000-0000-0000-0000-00000000D196")!
  private let card = PermissionPromptCard(paneWitness: "term-7", promptWitness: "toolu_01")

  private var request: PermissionPromptAnswerRequest {
    PermissionPromptAnswerRequest(hostID: hostID, paneID: "w1:p2", card: card, answer: .deny)
  }

  // MARK: - The intent reaches the presenter

  @Test("an answer asks the presenter to open the pane and answer it, as a notification does")
  func theRouterAsksForTheAnswer() {
    let presenter = TerminalPresenter()

    LiveActivityAnswerRouter.route(request, to: presenter)

    #expect(
      presenter.pendingOpen
        == .init(hostID: hostID, intent: .paneAnswering("w1:p2", card: card, answer: .deny)))
  }

  /// An unset handler fails only when the card's button is tapped, on a device.
  @Test("the app installs the intent's handler at launch")
  func theHandlerIsInstalled() {
    #expect(AnswerPermissionPromptIntent.handler != nil)
  }

  @Test("the intent hands its request to the handler, and an incomplete one hands nothing")
  func theIntentCallsTheHandler() async throws {
    let installed = AnswerPermissionPromptIntent.handler
    defer { AnswerPermissionPromptIntent.handler = installed }
    var received: [PermissionPromptAnswerRequest] = []
    AnswerPermissionPromptIntent.handler = { received.append($0) }

    _ = try await AnswerPermissionPromptIntent(request).perform()
    let incomplete = AnswerPermissionPromptIntent(request)
    incomplete.promptWitness = nil
    _ = try await incomplete.perform()

    #expect(received == [request])
  }

  /// Before iOS 27 the system may run it in the widget's process, where no handler is set.
  @Test("the intent fails, rather than answering nothing, in a process with no handler")
  func theIntentFailsWithoutAHandler() async {
    let installed = AnswerPermissionPromptIntent.handler
    defer { AnswerPermissionPromptIntent.handler = installed }
    AnswerPermissionPromptIntent.handler = nil

    await #expect(throws: AnswerPermissionPromptIntentError.notInTheApp) {
      _ = try await AnswerPermissionPromptIntent(request).perform()
    }
  }

  // MARK: - The built artifacts

  private func actions(in bundle: URL) throws -> [String: Any] {
    let data = try Data(
      contentsOf: bundle.appendingPathComponent("Metadata.appintents/extract.actionsdata"))
    let metadata = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    return try #require(metadata["actions"] as? [String: Any])
  }

  /// The intent lives in `DriverrCore`, so only the `AppIntentsPackage` declarations put it in
  /// either bundle's metadata. The app runs it, and the widget names it on the card.
  @Test("the app and the widget both list the intent, foreground and hidden from Shortcuts")
  func bothBundlesListTheIntent() throws {
    let widget = try #require(
      Bundle.main.builtInPlugInsURL?.appendingPathComponent("DriverrWatch.appex"))
    for bundle in [Bundle.main.bundleURL, widget] {
      let intent = try #require(
        try actions(in: bundle)["AnswerPermissionPromptIntent"] as? [String: Any],
        "\(bundle.lastPathComponent) does not list AnswerPermissionPromptIntent")
      #expect(intent["openAppWhenRun"] as? Bool == true)
      #expect(intent["isDiscoverable"] as? Bool == false)
    }
  }

  // MARK: - One read per blocked pane

  private func blocked(_ id: String, terminal: String = "term-7") -> Pane {
    Pane(
      id: id, tabID: "t1", workspaceID: "w1", title: "needs a decision",
      agent: Agent(name: "Claude", status: .blocked), terminalID: terminal)
  }

  @Test("a blocked pane is read once while it stays blocked on the same witness")
  func onceWhileBlocked() async {
    let probe = PromptCardProbe()
    var reads: [String] = []
    probe.read = { [card] pane in
      reads.append(pane.id)
      return card
    }
    var landings = 0
    probe.onCardLanded = { landings += 1 }

    probe.track(blocked: [blocked("w1:p2")])
    #expect(await probe.card(for: blocked("w1:p2")) == card)
    probe.track(blocked: [blocked("w1:p2")])
    #expect(await probe.card(for: blocked("w1:p2")) == card)

    #expect(reads == ["w1:p2"])
    #expect(probe.cards == ["w1:p2": card])
    #expect(landings == 1)
  }

  /// herdr reuses positional pane ids, and a pane that blocks again may wait on another prompt.
  @Test("a pane is read again on a new witness and after it stops being blocked")
  func readAgain() async {
    let probe = PromptCardProbe()
    var reads: [String] = []
    probe.read = { [card] pane in
      reads.append(pane.sessionWitness ?? "")
      return card
    }

    _ = await probe.card(for: blocked("w1:p2"))
    _ = await probe.card(for: blocked("w1:p2", terminal: "term-8"))
    probe.track(blocked: [])
    #expect(probe.cards.isEmpty)
    _ = await probe.card(for: blocked("w1:p2", terminal: "term-8"))

    #expect(reads == ["term-7", "term-8", "term-8"])
  }

  @Test("a read that finds no card is kept and tells nobody")
  func aNilReadIsKept() async {
    let probe = PromptCardProbe()
    var reads = 0
    probe.read = { _ in
      reads += 1
      return nil
    }
    var landings = 0
    probe.onCardLanded = { landings += 1 }

    probe.track(blocked: [blocked("w1:p2")])
    #expect(await probe.card(for: blocked("w1:p2")) == nil)
    probe.track(blocked: [blocked("w1:p2")])

    #expect(reads == 1)
    #expect(probe.cards.isEmpty)
    #expect(landings == 0)
  }

  @Test("a bounded wait says nothing when the read does not land in time")
  func aBoundedWaitTimesOut() async {
    let probe = PromptCardProbe()
    probe.read = { [card] _ in
      try? await Task.sleep(for: .seconds(30))
      return card
    }

    let result = await probe.card(for: blocked("w1:p2"), within: .milliseconds(50))
    // Cancels the read, and with it the sleep.
    probe.reset()

    #expect(result == nil)
  }

  @Test("a spent budget returns what has landed and starts no read")
  func aSpentBudgetStartsNoRead() async {
    let probe = PromptCardProbe()
    var reads = 0
    probe.read = { [card] _ in
      reads += 1
      return card
    }

    #expect(await probe.card(for: blocked("w1:p2"), within: .zero) == nil)
    #expect(reads == 0)
    _ = await probe.card(for: blocked("w1:p2"))
    #expect(await probe.card(for: blocked("w1:p2"), within: .zero) == .some(card))
    #expect(reads == 1)
  }

  @Test("a forgotten pane is read again")
  func aForgottenPaneIsReadAgain() async {
    let probe = PromptCardProbe()
    var reads = 0
    probe.read = { [card] _ in
      reads += 1
      return card
    }

    _ = await probe.card(for: blocked("w1:p2"))
    probe.forget("w1:p2")
    #expect(probe.cards.isEmpty)
    _ = await probe.card(for: blocked("w1:p2"))

    #expect(reads == 2)
  }

  @Test("a bounded wait returns a landed read, card or none")
  func aBoundedWaitReturnsTheRead() async {
    let probe = PromptCardProbe()
    probe.read = { [card] pane in pane.id == "w1:p2" ? card : nil }

    #expect(await probe.card(for: blocked("w1:p2"), within: .seconds(5)) == .some(card))
    #expect(await probe.card(for: blocked("w1:p3"), within: .seconds(5)) == .some(nil))
  }
}
