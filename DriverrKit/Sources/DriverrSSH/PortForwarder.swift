import DriverrCore
import Foundation
import NIOCore
import NIOPosix

/// A listener on the phone's loopback that carries each connection to a port on the host.
///
/// It binds `127.0.0.1` on a port the system picks, and opens one forwarded channel per
/// connection it accepts (`SSHTransport.directTCPIP(port:)`). A web view pointed at
/// `localURL` then talks to the host's dev server as if it were local.
///
/// `open` opens one channel and closes it again before it binds. A forward opens per
/// connection, so without that probe a dead port would fail only after the web view was up,
/// with no way to say why.
///
/// No NIOSSH type appears here, only NIO's TCP types. See the layering rule in `CLAUDE.md`.
public final class PortForwarder: Sendable {
  /// The port on the host that every connection reaches.
  public let remotePort: Int
  /// The port the listener took on the phone's loopback.
  public let localPort: Int
  /// A connection the host refused after the listener opened, such as a dev server that has
  /// stopped since. Only the newest is kept, because a page load opens several at once.
  /// Finishes when the forwarder closes.
  public let failures: AsyncStream<AppError>

  private let server: any Channel
  private let state: ForwarderState
  private let failureSignal: AsyncStream<AppError>.Continuation

  private init(
    remotePort: Int,
    localPort: Int,
    server: any Channel,
    state: ForwarderState,
    failures: AsyncStream<AppError>,
    failureSignal: AsyncStream<AppError>.Continuation
  ) {
    self.remotePort = remotePort
    self.localPort = localPort
    self.server = server
    self.state = state
    self.failures = failures
    self.failureSignal = failureSignal
  }

  /// The address a client on the phone uses.
  public var localURL: URL {
    URL(string: "http://127.0.0.1:\(localPort)/")!
  }

  /// Checks that the host accepts a forward to `port`, then starts listening.
  ///
  /// - Throws: whatever the probe's open throws, so `portUnreachable` for a refusal. Nothing
  ///   is bound then.
  public static func open(port: Int, over transport: any SSHTransport) async throws
    -> PortForwarder
  {
    let probe = try await transport.directTCPIP(port: port)
    await probe.close()

    let (failures, failureSignal) = AsyncStream.makeStream(
      of: AppError.self,
      bufferingPolicy: .bufferingNewest(1)
    )
    let state = ForwarderState()
    // NIO's shared group, never shut down, for the reason `NIOSSHTransport.connect` gives.
    let bootstrap = ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton)
      .serverChannelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
      .childChannelInitializer { child in
        child.eventLoop.makeCompletedFuture {
          let (bytes, sink) = AsyncStream.makeStream(of: Data.self)
          try child.pipeline.syncOperations.addHandler(LocalConnectionHandler(sink: sink))
          let accepted = state.accept(child) {
            Task {
              await relay(
                child, bytes: bytes, port: port, over: transport, state: state,
                failures: failureSignal)
            }
          }
          Diag210.record(
            "forwarder", child.localAddress?.port ?? -1,
            accepted ? "accept" : "rejected-accept",
            detail: "remote=\(child.remoteAddress?.port ?? -1)")
          if !accepted { child.close(promise: nil) }
        }
      }

    let server: any Channel
    do {
      server = try await bootstrap.bind(host: "127.0.0.1", port: 0).get()
    } catch {
      failureSignal.finish()
      throw AppError.channelFailed(reason: "Driverr could not open a local port for the preview.")
    }
    guard let localPort = server.localAddress?.port else {
      server.close(promise: nil)
      failureSignal.finish()
      throw AppError.channelFailed(reason: "Driverr could not open a local port for the preview.")
    }
    Diag210.record("forwarder", localPort, "bind")
    return PortForwarder(
      remotePort: port,
      localPort: localPort,
      server: server,
      state: state,
      failures: failures,
      failureSignal: failureSignal
    )
  }

  /// Stops listening, and ends every connection and forwarded channel. Safe to call twice.
  ///
  /// Returns once every connection's relay has ended, so a caller can count on nothing still
  /// being open.
  public func close() async {
    let open = state.close()
    Diag210.record("forwarder", localPort, "close-start")
    do {
      try await server.close().get()
      Diag210.record("forwarder", localPort, "listener-closed", detail: "active=\(server.isActive)")
    } catch {
      Diag210.record("forwarder", localPort, "listener-close-error", detail: "\(error)")
    }
    for child in open.connections { child.close(promise: nil) }
    for relay in open.relays { relay.cancel() }
    for forwarded in open.forwarded { await forwarded.close() }
    for relay in open.relays { await relay.value }
    failureSignal.finish()
  }

  /// Carries one local connection to the host and back, until either end closes.
  private static func relay(
    _ child: any Channel,
    bytes: AsyncStream<Data>,
    port: Int,
    over transport: any SSHTransport,
    state: ForwarderState,
    failures: AsyncStream<AppError>.Continuation
  ) async {
    let forwarded: any ForwardedChannel
    do {
      forwarded = try await openForwarded(port: port, over: transport)
    } catch {
      if !state.isClosed {
        failures.yield(
          error as? AppError
            ?? .channelFailed(reason: "The host refused the forwarded connection."))
      }
      child.close(promise: nil)
      state.finished(child, forwarded: nil)
      return
    }
    guard state.track(forwarded) else {
      // The forwarder closed while the channel opened.
      await forwarded.close()
      child.close(promise: nil)
      state.finished(child, forwarded: nil)
      return
    }

    // Each direction buffers in an unbounded `AsyncStream`, so there is no backpressure: a
    // fast sender and a slow reader grow memory. Accepted for a dev server's pages.
    //
    // Whichever direction ends first ends the connection. A server that closes after its
    // answer ends it from the far side; a client that hangs up ends it from this one.
    await withTaskGroup(of: Void.self) { group in
      group.addTask {
        for await data in bytes {
          do { try await forwarded.send(data) } catch { break }
        }
      }
      group.addTask {
        do {
          for try await data in forwarded.output {
            var buffer = child.allocator.buffer(capacity: data.count)
            buffer.writeBytes(data)
            // Awaited, so every byte is on the socket before the close below.
            try await child.writeAndFlush(buffer)
          }
        } catch {}
      }
      await group.next()
      group.cancelAll()
    }
    await forwarded.close()
    child.close(promise: nil)
    state.finished(child, forwarded: forwarded)
  }
}

/// Opens a forwarded channel, or gives up when the relay is cancelled.
///
/// The open waits for the host's answer and does not see cancellation, so a `close()` that
/// awaited it would wait as long as the host takes. On cancellation this throws at once, and
/// a channel the host answers later is closed when it arrives.
private func openForwarded(port: Int, over transport: any SSHTransport) async throws
  -> any ForwardedChannel
{
  let race = OpenRace()
  return try await withTaskCancellationHandler {
    try await withCheckedThrowingContinuation { continuation in
      race.start(continuation)
      Task {
        do {
          let channel = try await transport.directTCPIP(port: port)
          if !race.finish(.success(channel)) { await channel.close() }
        } catch {
          race.finish(.failure(error))
        }
      }
    }
  } onCancel: {
    race.finish(.failure(CancellationError()))
  }
}

/// One open's outcome, delivered once: by the host's answer or by cancellation, whichever is
/// first.
private final class OpenRace: @unchecked Sendable {
  private let lock = NSLock()
  private var continuation: CheckedContinuation<any ForwardedChannel, any Error>?
  /// An outcome that came before `start`, as a cancellation can.
  private var early: Result<any ForwardedChannel, any Error>?
  private var isDone = false

  func start(_ continuation: CheckedContinuation<any ForwardedChannel, any Error>) {
    let outcome: Result<any ForwardedChannel, any Error>? = lock.withLock {
      if let early {
        isDone = true
        return early
      }
      self.continuation = continuation
      return nil
    }
    if let outcome { continuation.resume(with: outcome) }
  }

  /// Delivers `outcome`, and answers `false` when another outcome was delivered first.
  @discardableResult
  func finish(_ outcome: Result<any ForwardedChannel, any Error>) -> Bool {
    let (delivered, waiting): (Bool, CheckedContinuation<any ForwardedChannel, any Error>?) =
      lock.withLock {
        guard !isDone, early == nil else { return (false, nil) }
        guard let continuation else {
          early = outcome
          return (true, nil)
        }
        isDone = true
        self.continuation = nil
        return (true, continuation)
      }
    waiting?.resume(with: outcome)
    return delivered
  }
}

/// What a `PortForwarder` has open, behind a lock: NIO's accept runs on its event loop, and
/// relays and `close()` run anywhere.
private final class ForwarderState: @unchecked Sendable {
  private let lock = NSLock()
  private var closed = false
  private var connections: [ObjectIdentifier: any Channel] = [:]
  private var relays: [ObjectIdentifier: Task<Void, Never>] = [:]
  private var forwarded: [ObjectIdentifier: any ForwardedChannel] = [:]

  var isClosed: Bool { lock.withLock { closed } }

  /// Records an accepted connection and starts its relay, or answers `false` once closed.
  func accept(_ child: any Channel, start: () -> Task<Void, Never>) -> Bool {
    lock.withLock {
      guard !closed else { return false }
      let id = ObjectIdentifier(child)
      connections[id] = child
      relays[id] = start()
      return true
    }
  }

  /// Records a relay's forwarded channel, or answers `false` once closed.
  func track(_ channel: any ForwardedChannel) -> Bool {
    lock.withLock {
      guard !closed else { return false }
      forwarded[ObjectIdentifier(channel)] = channel
      return true
    }
  }

  func finished(_ child: any Channel, forwarded channel: (any ForwardedChannel)?) {
    lock.withLock {
      let id = ObjectIdentifier(child)
      connections[id] = nil
      relays[id] = nil
      if let channel { forwarded[ObjectIdentifier(channel)] = nil }
    }
  }

  /// Marks the forwarder closed and hands back everything still open.
  func close() -> (
    connections: [any Channel], relays: [Task<Void, Never>], forwarded: [any ForwardedChannel]
  ) {
    lock.withLock {
      closed = true
      return (Array(connections.values), Array(relays.values), Array(forwarded.values))
    }
  }
}

/// Moves a local connection's bytes into an `AsyncStream`, and ends it when the client hangs
/// up.
private final class LocalConnectionHandler: ChannelInboundHandler {
  typealias InboundIn = ByteBuffer

  private let sink: AsyncStream<Data>.Continuation

  init(sink: AsyncStream<Data>.Continuation) {
    self.sink = sink
  }

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    let buffer = unwrapInboundIn(data)
    sink.yield(Data(buffer.readableBytesView))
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

/// DIAGNOSTIC for #210, never merged. A process-wide record of every port the SSH tests and
/// the forwarder bind, accept on and close, with a monotonic time, so a failing sample can say
/// who held the forwarder's old port.
enum Diag210 {
  struct Entry: Sendable {
    let nanos: UInt64
    let owner: String
    let port: Int
    let event: String
    let detail: String
  }

  private static let lock = NSLock()
  nonisolated(unsafe) private static var entries: [Entry] = []

  static func record(_ owner: String, _ port: Int, _ event: String, detail: String = "") {
    let entry = Entry(
      nanos: DispatchTime.now().uptimeNanoseconds, owner: owner, port: port, event: event,
      detail: detail)
    lock.withLock { entries.append(entry) }
  }

  static func snapshot() -> [Entry] { lock.withLock { entries } }

  static var now: UInt64 { DispatchTime.now().uptimeNanoseconds }

  /// One line on standard error, unbuffered, so it lands in the CI log beside the test output.
  static func emit(_ line: String) {
    FileHandle.standardError.write(Data("DIAG210 \(line)\n".utf8))
  }
}
