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
      // DIAGNOSTIC #210: the same check as `#expect(throws:)`, explained when it fails.
      let port = forwarder.localPort
      let before = Diag210.now
      do {
        let probe = try await TCPClient.connect(port: port)
        Issue.record("DIAG210 a connect to the closed forwarder's port \(port) succeeded")
        await explain210(probe, port: port, checkStarted: before)
      } catch {
        Diag210.emit("pass port=\(port) error=\(error)")
      }
      // Twice is harmless.
      await forwarder.close()
    }
    await target.stop()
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

  static func start(_ behaviour: Behaviour) async throws -> TCPTarget {
    let channel = try await ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton)
      .serverChannelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
      .childChannelInitializer { child in
        child.eventLoop.makeCompletedFuture {
          try child.pipeline.syncOperations.addHandler(TargetHandler(behaviour: behaviour))
        }
      }
      .bind(host: "127.0.0.1", port: 0).get()
    Diag210.record("tcp-target", channel.localAddress!.port!, "bind")
    return TCPTarget(port: channel.localAddress!.port!, channel: channel)
  }

  /// A port that was free a moment ago and has nothing listening on it now.
  static func unusedPort() async throws -> Int {
    let target = try await start(.echo)
    await target.stop()
    return target.port
  }

  func stop() async {
    try? await channel.close().get()
    Diag210.record("tcp-target", port, "close")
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
    Diag210.record(
      "tcp-client", channel.localAddress?.port ?? -1, "connect", detail: "to=\(port)")
    return TCPClient(channel: channel, received: received)
  }

  /// DIAGNOSTIC #210.
  var addresses: String {
    "local=\(channel.localAddress.map { "\($0)" } ?? "nil") remote=\(channel.remoteAddress.map { "\($0)" } ?? "nil") active=\(channel.isActive)"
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

// MARK: - DIAGNOSTIC #210, never merged

/// Says who answered a connect to the closed forwarder's port: the forwarder itself, another
/// listener in this process, a child process, or nothing that stays.
private func explain210(_ probe: TCPClient, port: Int, checkStarted: UInt64) async {
  let failedAt = Diag210.now
  Diag210.emit("FAIL port=\(port) connect-took-us=\((failedAt - checkStarted) / 1000)")
  Diag210.emit("FAIL client \(probe.addresses)")
  let raw = await offPool { rawConnect(port) }
  Diag210.emit("FAIL raw-connect \(raw)")
  // `sudo -n` on the hosted runner sees every user's sockets; plain lsof sees only ours.
  let lsof = await offPool { run210("/usr/bin/sudo", ["-n", "/usr/sbin/lsof", "-nP", "-iTCP:\(port)"]) }
  for line in lsof.split(separator: "\n") { Diag210.emit("FAIL sudo-lsof \(line)") }
  let ownLsof = await offPool { run210("/usr/sbin/lsof", ["-nP", "-iTCP:\(port)"]) }
  for line in ownLsof.split(separator: "\n") { Diag210.emit("FAIL lsof \(line)") }
  // No netstat: inside the test process it lists no inet sockets (measured 2026-12-13).
  // Writes, then reads what comes back for up to a second: an SSH banner, an echo, or a close.
  try? await probe.write("DIAG210\n")
  let first: String
  do {
    first = try await within(.seconds(1)) { try await probe.read(count: 1) }.debugDescription
  } catch {
    first = "nothing within 1 s"
  }
  let rest: String
  do {
    rest = try await within(.milliseconds(500)) { try await probe.readToEnd() }.debugDescription
      + " then closed"
  } catch {
    rest = "still open after 0.5 s"
  }
  let answer = "first=\(first) rest=\(rest)"
  Diag210.emit("FAIL answer \(answer) after: \(probe.addresses)")
  let entries = Diag210.snapshot()
  for entry in entries where entry.port == port {
    Diag210.emit(
      "FAIL registry t-fail-ms=\(Int64(entry.nanos) - Int64(failedAt) < 0 ? "-" : "+")\(abs(Int64(entry.nanos) - Int64(failedAt)) / 1_000_000) \(entry.owner) \(entry.port) \(entry.event) \(entry.detail)"
    )
  }
  for entry in entries where entry.event == "rejected-accept" {
    Diag210.emit("FAIL rejected-accept local=\(entry.port) \(entry.detail)")
  }
  let binds = entries.filter { $0.event == "bind" || $0.event == "connect" }
    .map { "\($0.owner.prefix(3)):\($0.port)" }
  Diag210.emit("FAIL port-sequence \(binds.joined(separator: " "))")
  await probe.close()
}

private func offPool<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
  await withCheckedContinuation { continuation in
    DispatchQueue.global().async { continuation.resume(returning: work()) }
  }
}

/// A blocking `connect(2)` to 127.0.0.1:`port`, with its errno and the source port.
private func rawConnect(_ port: Int) -> String {
  let fd = socket(AF_INET, SOCK_STREAM, 0)
  guard fd >= 0 else { return "socket errno=\(errno)" }
  defer { close(fd) }
  var address = sockaddr_in()
  address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
  address.sin_family = sa_family_t(AF_INET)
  address.sin_port = in_port_t(UInt16(port).bigEndian)
  address.sin_addr.s_addr = inet_addr("127.0.0.1")
  let result = withUnsafePointer(to: &address) {
    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
      connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
    }
  }
  if result != 0 { return "refused? errno=\(errno)" }
  var local = sockaddr_in()
  var length = socklen_t(MemoryLayout<sockaddr_in>.size)
  _ = withUnsafeMutablePointer(to: &local) {
    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
  }
  var timeout = timeval(tv_sec: 0, tv_usec: 300_000)
  setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
  var buffer = [UInt8](repeating: 0, count: 64)
  let count = recv(fd, &buffer, buffer.count, 0)
  let readErrno = errno
  let text = count > 0 ? String(decoding: buffer[0..<count], as: UTF8.self).debugDescription : ""
  return "CONNECTED from=\(UInt16(bigEndian: local.sin_port)) recv=\(count) errno=\(count < 0 ? readErrno : 0) \(text)"
}

private func run210(_ path: String, _ arguments: [String]) -> String {
  let process = Process()
  process.executableURL = URL(fileURLWithPath: path)
  process.arguments = arguments
  let pipe = Pipe()
  process.standardOutput = pipe
  process.standardError = pipe
  do { try process.run() } catch { return "could not run \(path): \(error)" }
  let data = pipe.fileHandleForReading.readDataToEndOfFile()
  process.waitUntilExit()
  return String(decoding: data, as: UTF8.self) + " [exit \(process.terminationStatus)]"
}
