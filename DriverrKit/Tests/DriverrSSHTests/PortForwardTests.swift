import DriverrCore
import Foundation
import NIOCore
import NIOPosix
import Testing
@testable import DriverrSSH

/// A port forward over a real SSH server: `NIOSSHTransport.directTCPIP` and `PortForwarder`.
///
/// The server is `EmbeddedSSHServer` with `forwardsTCP`, so its forwards behave as OpenSSH's
/// do: a refused target fails the open, and a target that closes sends EOF. Every wait has a
/// deadline that fails the test, because a relay that never ends would otherwise hang it.
@Suite("Port forwarding", .timeLimit(.minutes(1)))
struct PortForwardTests {
  private static let username = "carson"
  private static let password = "hunter2"

  /// A connected transport on a forwarding server, torn down after `body`.
  private func withForwardingServer(
    _ body: (EmbeddedSSHServer, NIOSSHTransport) async throws -> Void
  ) async throws {
    let server = try await EmbeddedSSHServer(
      username: Self.username, password: Self.password, forwardsTCP: true)
    let transport = NIOSSHTransport()
    do {
      let host = DriverrCore.Host(
        name: "embedded", hostname: "127.0.0.1", port: server.port, username: Self.username)
      try await transport.connect(to: host, hostKeyValidator: TrustingValidator())
      try await transport.authenticate(.password(Self.password))
      try await body(server, transport)
    } catch {
      await transport.disconnect()
      await server.stop()
      throw error
    }
    await transport.disconnect()
    await server.stop()
  }

  @Test("a forwarded channel carries bytes both ways and asks the host for localhost")
  func directTCPIPRoundTrips() async throws {
    let target = try await TCPTarget.start(.echo)
    try await withForwardingServer { server, transport in
      let channel = try await transport.directTCPIP(port: target.port)
      try await channel.send(Data("ping".utf8))
      let echoed = try await within(.seconds(5)) {
        var received = Data()
        for try await chunk in channel.output {
          received.append(chunk)
          if received.count >= 4 { break }
        }
        return received
      }
      #expect(String(decoding: echoed, as: UTF8.self) == "ping")
      #expect(server.forwards.requestedHosts == ["localhost"])
      await channel.close()
    }
    await target.stop()
  }

  @Test("two clients of one forwarder each get their own channel and their own bytes")
  func twoClientsAreIndependent() async throws {
    let target = try await TCPTarget.start(.echo)
    try await withForwardingServer { server, transport in
      let forwarder = try await PortForwarder.open(port: target.port, over: transport)
      #expect(forwarder.localURL.absoluteString == "http://127.0.0.1:\(forwarder.localPort)/")
      async let first = exchange("first client", port: forwarder.localPort, closesAfter: true)
      async let second = exchange("second", port: forwarder.localPort, closesAfter: true)
      let (one, two) = try await (first, second)
      #expect(one == "first client")
      #expect(two == "second")
      // The probe, then one channel per client.
      #expect(server.forwards.opened == 3)
      #expect(server.forwards.requestedHosts == ["localhost", "localhost", "localhost"])
      await forwarder.close()
    }
    await target.stop()
  }

  @Test("a target that answers and closes reaches the client whole, then as a close")
  func aClosingTargetEndsTheClient() async throws {
    let target = try await TCPTarget.start(.greetAndClose("HTTP/1.1 200 OK\r\n\r\nhello"))
    try await withForwardingServer { _, transport in
      let forwarder = try await PortForwarder.open(port: target.port, over: transport)
      let client = try await TCPClient.connect(port: forwarder.localPort)
      // Reads to the end: a missing close is a timeout, not a pass.
      let received = try await within(.seconds(5)) { try await client.readToEnd() }
      #expect(received == "HTTP/1.1 200 OK\r\n\r\nhello")
      await forwarder.close()
    }
    await target.stop()
  }

  @Test("a port nothing listens on is refused when the forwarder opens, naming the port")
  func aDeadPortIsRefusedAtOpen() async throws {
    let deadPort = try await TCPTarget.unusedPort()
    try await withForwardingServer { server, transport in
      await #expect(throws: AppError.portUnreachable(host: "127.0.0.1", port: deadPort)) {
        _ = try await PortForwarder.open(port: deadPort, over: transport)
      }
      #expect(server.forwards.opened == 0)
      // The link survives a refused forward.
      let result = try await transport.execChannel(command: "echo still up")
      #expect(result.standardOutput == "still up\n")
    }
  }

  @Test("closing the forwarder refuses new clients and closes every forwarded channel")
  func closeEndsEverything() async throws {
    let target = try await TCPTarget.start(.echo)
    try await withForwardingServer { server, transport in
      let forwarder = try await PortForwarder.open(port: target.port, over: transport)
      // A client that stays connected, so close has something live to end.
      let client = try await TCPClient.connect(port: forwarder.localPort)
      try await client.write("hold")
      #expect(try await within(.seconds(5)) { try await client.read(count: 4) } == "hold")
      #expect(server.forwards.live == 1)

      await forwarder.close()
      #expect(try await within(.seconds(5)) { try await client.readToEnd() } == "")
      try await waitUntil("every forwarded channel closed") { server.forwards.live == 0 }
      try await expectRefusesNewClients(forwarder, server: server)
      // Twice is harmless.
      await forwarder.close()
    }
    await target.stop()
  }

  /// Issue #210. "Refuses new clients" is read off the forwarder, not off whether a connect
  /// to its old port fails. On the hosted runner such a connect succeeded with the forwarder
  /// closed: a process spawn in flight elsewhere in the test process held the closed
  /// listener for a moment (inferred; issue #210 has the measurements). The stand-in here
  /// takes the connect and ends it, which makes that outcome certain.
  @Test("a closed forwarder still reads as closed when something else listens on its old port")
  func closeIsCheckedOnTheForwarderNotThePort() async throws {
    let target = try await TCPTarget.start(.echo)
    try await withForwardingServer { server, transport in
      let forwarder = try await PortForwarder.open(port: target.port, over: transport)
      let client = try await TCPClient.connect(port: forwarder.localPort)
      try await client.write("hold")
      #expect(try await within(.seconds(5)) { try await client.read(count: 4) } == "hold")

      await forwarder.close()
      #expect(try await within(.seconds(5)) { try await client.readToEnd() } == "")
      try await waitUntil("every forwarded channel closed") { server.forwards.live == 0 }
      let neighbour = try await TCPTarget.startWhenFree(.greetAndClose(""), port: forwarder.localPort)
      try await expectRefusesNewClients(forwarder, server: server)
      await neighbour.stop()
    }
    await target.stop()
  }

  /// After `close()`, the forwarder takes no new client: it accepts nothing and opens no
  /// forwarded channel. A connect to its old port may still succeed (see
  /// `closeIsCheckedOnTheForwarderNotThePort`). A forwarder that took that client would hold
  /// it open, so the probe's end is the signal to read the counts.
  private func expectRefusesNewClients(
    _ forwarder: PortForwarder, server: EmbeddedSSHServer
  ) async throws {
    let accepted = forwarder.acceptCount
    let opened = server.forwards.opened
    if let probe = try? await TCPClient.connect(port: forwarder.localPort) {
      _ = try await within(.seconds(5)) { try await probe.readToEnd() }
      await probe.close()
    }
    #expect(forwarder.acceptCount == accepted)
    #expect(server.forwards.opened == opened)
  }

  @Test("a disconnect ends a live client with a close")
  func aDisconnectEndsTheClient() async throws {
    let target = try await TCPTarget.start(.echo)
    try await withForwardingServer { _, transport in
      let forwarder = try await PortForwarder.open(port: target.port, over: transport)
      let client = try await TCPClient.connect(port: forwarder.localPort)
      try await client.write("up")
      #expect(try await within(.seconds(5)) { try await client.read(count: 2) } == "up")

      await transport.disconnect()
      #expect(try await within(.seconds(5)) { try await client.readToEnd() } == "")
      await forwarder.close()
    }
    await target.stop()
  }

  @Test("a forward on the fake answers a request with the canned page through a real listener")
  func theFakeServesAPage() async throws {
    let transport = FakeSSHTransport()
    try await transport.connect(
      to: DriverrCore.Host(name: "fake", hostname: "workbox", username: "carson"),
      hostKeyValidator: TrustingValidator())
    try await transport.authenticate(.password("x"))
    let forwarder = try await PortForwarder.open(port: 5173, over: transport)
    let client = try await TCPClient.connect(port: forwarder.localPort)
    try await client.write("GET / HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n")
    let response = try await within(.seconds(5)) { try await client.readToEnd() }
    #expect(response.hasPrefix("HTTP/1.1 200 OK\r\n"))
    #expect(response.contains("Driverr test page on port 5173"))
    // The probe, then the client's channel.
    #expect(await transport.forwardedPorts == [5173, 5173])
    await forwarder.close()
    #expect(await transport.openForwardCount == 0)
  }

  @Test("a refused port on the fake throws portUnreachable and opens no listener")
  func theFakeRefusesAPort() async throws {
    let transport = FakeSSHTransport()
    try await transport.connect(
      to: DriverrCore.Host(name: "fake", hostname: "workbox", username: "carson"),
      hostKeyValidator: TrustingValidator())
    try await transport.authenticate(.password("x"))
    await transport.refusePort(8080)
    await #expect(throws: AppError.portUnreachable(host: "workbox", port: 8080)) {
      _ = try await PortForwarder.open(port: 8080, over: transport)
    }
  }

  @Test("a forwarder over the fake reports a refusal that comes after it opened")
  func aLaterRefusalIsReported() async throws {
    let transport = FakeSSHTransport()
    try await transport.connect(
      to: DriverrCore.Host(name: "fake", hostname: "workbox", username: "carson"),
      hostKeyValidator: TrustingValidator())
    try await transport.authenticate(.password("x"))
    let forwarder = try await PortForwarder.open(port: 3000, over: transport)
    // The dev server stops.
    await transport.refusePort(3000)
    let client = try await TCPClient.connect(port: forwarder.localPort)
    #expect(try await within(.seconds(5)) { try await client.readToEnd() } == "")
    let failure = try await within(.seconds(5)) {
      var iterator = forwarder.failures.makeAsyncIterator()
      return await iterator.next()
    }
    #expect(failure == .portUnreachable(host: "workbox", port: 3000))
    await forwarder.close()
  }

  @Test("closing the forwarder does not wait for a channel the host has not answered yet")
  func aCloseDoesNotWaitForAParkedOpen() async throws {
    let fake = FakeSSHTransport()
    try await fake.connect(
      to: DriverrCore.Host(name: "fake", hostname: "workbox", username: "carson"),
      hostKeyValidator: TrustingValidator())
    try await fake.authenticate(.password("x"))
    let transport = HoldingTransport(inner: fake)
    let forwarder = try await PortForwarder.open(port: 3000, over: transport)
    let client = try await TCPClient.connect(port: forwarder.localPort)
    try await waitUntil("the client's open is held") { transport.heldCount == 1 }

    // Whatever happens below, the held open is let go, so a failure cannot park the run.
    defer { transport.release() }

    // The host has not answered the client's channel, and closing must not wait for it. An
    // unstructured task, because a task group would wait for a close that never returns.
    let closed = ClosedFlag()
    Task {
      await forwarder.close()
      closed.set()
    }
    try await waitUntil("the close returns with the open still held") { closed.isSet }
    #expect(transport.releasedCount == 0)
    #expect(try await within(.seconds(5)) { try await client.readToEnd() } == "")

    // When the answer comes, the late channel is closed, not left open.
    transport.release()
    try await waitUntil("the late channel is opened and closed") {
      transport.releasedCount == 1
    }
    let fakeOpen = try await within(.seconds(5)) {
      while true {
        let opened = await fake.forwardedPorts.count
        let open = await fake.openForwardCount
        if opened >= 2, open == 0 { return open }
        try await Task.sleep(for: .milliseconds(10))
      }
    }
    #expect(fakeOpen == 0)
  }
}

// MARK: - Helpers

/// Set once, read from any thread.
private final class ClosedFlag: @unchecked Sendable {
  private let lock = NSLock()
  private var value = false
  var isSet: Bool { lock.withLock { value } }
  func set() { lock.withLock { value = true } }
}

/// Passes everything to the fake, but holds every forward after the probe until released,
/// as a host that has not answered the channel open yet.
private final class HoldingTransport: SSHTransport, @unchecked Sendable {
  private let inner: FakeSSHTransport
  private let lock = NSLock()
  private var opens = 0
  private var held: [CheckedContinuation<Void, Never>] = []
  private var released = 0

  init(inner: FakeSSHTransport) {
    self.inner = inner
  }

  var heldCount: Int { lock.withLock { held.count } }
  var releasedCount: Int { lock.withLock { released } }

  func release() {
    let waiting = lock.withLock {
      let waiting = held
      held = []
      return waiting
    }
    for continuation in waiting { continuation.resume() }
  }

  func directTCPIP(port: Int) async throws -> any ForwardedChannel {
    let isProbe = lock.withLock {
      opens += 1
      return opens == 1
    }
    if !isProbe {
      await withCheckedContinuation { continuation in
        lock.withLock { held.append(continuation) }
      }
    }
    let channel = try await inner.directTCPIP(port: port)
    if !isProbe { lock.withLock { released += 1 } }
    return channel
  }

  func connect(to host: DriverrCore.Host, hostKeyValidator: any HostKeyValidator) async throws {
    try await inner.connect(to: host, hostKeyValidator: hostKeyValidator)
  }
  func authenticate(_ method: SSHAuthMethod) async throws { try await inner.authenticate(method) }
  func ptyChannel(size: TerminalSize) async throws -> any PTYChannel {
    try await inner.ptyChannel(size: size)
  }
  func execChannel(command: String) async throws -> CommandResult {
    try await inner.execChannel(command: command)
  }
  func execStream(command: String) async throws -> any ExecStream {
    try await inner.execStream(command: command)
  }
  func disconnect() async { await inner.disconnect() }
  var disconnections: AsyncStream<AppError> { get async { await inner.disconnections } }
  var authenticationBanners: AsyncStream<String> { get async { await inner.authenticationBanners } }
}

private struct TrustingValidator: HostKeyValidator {
  func validate(_ key: SSHHostKey, for host: DriverrCore.Host) async -> HostKeyDecision { .trust }
}

private struct Timeout: Error, CustomStringConvertible {
  let description: String
}

/// Runs `body`, or throws when `limit` passes first.
private func within<T: Sendable>(
  _ limit: Duration,
  _ body: @escaping @Sendable () async throws -> T
) async throws -> T {
  try await withThrowingTaskGroup(of: T.self) { group in
    group.addTask { try await body() }
    group.addTask {
      try await Task.sleep(for: limit)
      throw Timeout(description: "nothing within \(limit)")
    }
    let result = try await group.next()!
    group.cancelAll()
    return result
  }
}

/// Polls `condition` and fails the test when it does not hold within five seconds.
private func waitUntil(
  _ what: String,
  _ condition: @Sendable () -> Bool
) async throws {
  let deadline = ContinuousClock.now + .seconds(5)
  while ContinuousClock.now < deadline {
    if condition() { return }
    try await Task.sleep(for: .milliseconds(10))
  }
  if condition() { return }
  Issue.record("Timed out waiting until \(what)")
  throw Timeout(description: what)
}

/// Writes `text` through the forwarder and reads the same number of bytes back.
private func exchange(_ text: String, port: Int, closesAfter: Bool) async throws -> String {
  let client = try await TCPClient.connect(port: port)
  try await client.write(text)
  let answer = try await within(.seconds(5)) { try await client.read(count: text.utf8.count) }
  if closesAfter { await client.close() }
  return answer
}

/// A plain TCP server on the loopback: the dev server a forward reaches.
private final class TCPTarget: Sendable {
  enum Behaviour: Sendable {
    /// Writes back whatever it reads.
    case echo
    /// Writes the text as soon as a client connects, then closes.
    case greetAndClose(String)
  }

  let port: Int
  private let channel: any Channel

  private init(port: Int, channel: any Channel) {
    self.port = port
    self.channel = channel
  }

  /// `port` 0 lets the system pick, as every forward target here does.
  static func start(_ behaviour: Behaviour, port: Int = 0) async throws -> TCPTarget {
    let channel = try await ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton)
      .serverChannelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
      .childChannelInitializer { child in
        child.eventLoop.makeCompletedFuture {
          try child.pipeline.syncOperations.addHandler(TargetHandler(behaviour: behaviour))
        }
      }
      .bind(host: "127.0.0.1", port: port).get()
    return TCPTarget(port: channel.localAddress!.port!, channel: channel)
  }

  /// Binds `port` once it is free. A spawn in flight can hold a just-closed listener's port
  /// for a moment (issue #210), and the bind fails with "Address already in use" until then.
  /// Retries only that error, for five seconds, then throws it. Any other error throws at once.
  static func startWhenFree(_ behaviour: Behaviour, port: Int) async throws -> TCPTarget {
    let deadline = ContinuousClock.now + .seconds(5)
    while true {
      do {
        return try await start(behaviour, port: port)
      } catch let error as IOError where error.errnoCode == EADDRINUSE {
        if ContinuousClock.now >= deadline { throw error }
        try await Task.sleep(for: .milliseconds(10))
      }
    }
  }

  /// A port that was free a moment ago and has nothing listening on it now.
  static func unusedPort() async throws -> Int {
    let target = try await start(.echo)
    await target.stop()
    return target.port
  }

  func stop() async {
    try? await channel.close().get()
  }
}

private final class TargetHandler: ChannelInboundHandler {
  typealias InboundIn = ByteBuffer
  typealias OutboundOut = ByteBuffer

  private let behaviour: TCPTarget.Behaviour

  init(behaviour: TCPTarget.Behaviour) {
    self.behaviour = behaviour
  }

  func channelActive(context: ChannelHandlerContext) {
    if case .greetAndClose(let text) = behaviour {
      let channel = context.channel
      var buffer = channel.allocator.buffer(capacity: text.utf8.count)
      buffer.writeString(text)
      channel.writeAndFlush(buffer).whenComplete { _ in channel.close(promise: nil) }
    }
    context.fireChannelActive()
  }

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    guard case .echo = behaviour else { return }
    context.writeAndFlush(data, promise: nil)
  }
}

/// A client of the forwarder's listener, as a web view would be.
///
/// Read by one caller at a time, which every test here is. That makes the unchecked
/// conformance sound.
private final class TCPClient: @unchecked Sendable {
  private let channel: any Channel
  private var iterator: AsyncStream<Data>.Iterator

  private init(channel: any Channel, received: AsyncStream<Data>) {
    self.channel = channel
    iterator = received.makeAsyncIterator()
  }

  static func connect(port: Int) async throws -> TCPClient {
    let (received, sink) = AsyncStream.makeStream(of: Data.self)
    let channel = try await ClientBootstrap(group: MultiThreadedEventLoopGroup.singleton)
      .channelInitializer { channel in
        channel.eventLoop.makeCompletedFuture {
          try channel.pipeline.syncOperations.addHandler(ClientReadHandler(sink: sink))
        }
      }
      .connect(host: "127.0.0.1", port: port).get()
    return TCPClient(channel: channel, received: received)
  }

  func write(_ text: String) async throws {
    try await channel.writeAndFlush(ByteBuffer(string: text))
  }

  /// Reads until `count` bytes have arrived.
  func read(count: Int) async throws -> String {
    await read(until: { $0.count >= count })
  }

  /// Reads until the server closes, and answers everything read since the last read.
  func readToEnd() async throws -> String {
    await read(until: { _ in false })
  }

  func close() async {
    try? await channel.close().get()
  }

  private func read(until done: (Data) -> Bool) async -> String {
    var received = Data()
    while !done(received), let chunk = await iterator.next() {
      received.append(chunk)
    }
    return String(decoding: received, as: UTF8.self)
  }
}

private final class ClientReadHandler: ChannelInboundHandler {
  typealias InboundIn = ByteBuffer

  private let sink: AsyncStream<Data>.Continuation

  init(sink: AsyncStream<Data>.Continuation) {
    self.sink = sink
  }

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    sink.yield(Data(unwrapInboundIn(data).readableBytesView))
  }

  func channelInactive(context: ChannelHandlerContext) {
    sink.finish()
    context.fireChannelInactive()
  }

  func errorCaught(context: ChannelHandlerContext, error: any Error) {
    sink.finish()
    context.close(promise: nil)
  }
}
