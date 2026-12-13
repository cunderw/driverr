// DIAGNOSTIC for #210, never merged. After a listener on 127.0.0.1 closes, can a connect to
// its port still complete a handshake? Three conditions, counted separately.
import Foundation

func makeListener() -> (Int32, UInt16) {
  let fd = socket(AF_INET, SOCK_STREAM, 0)
  var on: Int32 = 1
  setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
  var a = sockaddr_in()
  a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); a.sin_family = sa_family_t(AF_INET)
  a.sin_addr.s_addr = inet_addr("127.0.0.1"); a.sin_port = 0
  _ = withUnsafePointer(to: &a) {
    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
  }
  listen(fd, 128)
  var len = socklen_t(MemoryLayout<sockaddr_in>.size)
  _ = withUnsafeMutablePointer(to: &a) {
    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) }
  }
  return (fd, UInt16(bigEndian: a.sin_port))
}

/// A blocking connect; the fd stays open on success so the caller can hold or close it.
func connectTo(_ port: UInt16) -> Int32? {
  let fd = socket(AF_INET, SOCK_STREAM, 0)
  var a = sockaddr_in()
  a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); a.sin_family = sa_family_t(AF_INET)
  a.sin_addr.s_addr = inet_addr("127.0.0.1"); a.sin_port = port.bigEndian
  let r = withUnsafePointer(to: &a) {
    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
  }
  if r == 0 { return fd }
  close(fd)
  return nil
}

func spawnTrue(_ how: String) {
  if how == "Process" {
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh"); p.arguments = ["-c", "sleep 0.05"]
    try? p.run(); p.waitUntilExit()
  } else if how == "posix_spawn-cloexec-default" {
    var pid: pid_t = 0
    var attr: posix_spawnattr_t? = nil
    posix_spawnattr_init(&attr)
    posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT))
    let args: [UnsafeMutablePointer<CChar>?] = [strdup("/bin/sh"), strdup("-c"), strdup("sleep 0.05"), nil]
    posix_spawn(&pid, "/bin/sh", nil, &attr, args, environ)
    posix_spawnattr_destroy(&attr)
    var status: Int32 = 0; waitpid(pid, &status, 0)
  } else {
    var pid: pid_t = 0
    let args: [UnsafeMutablePointer<CChar>?] = [strdup("/bin/sh"), strdup("-c"), strdup("sleep 0.05"), nil]
    posix_spawn(&pid, "/bin/sh", nil, nil, args, environ)
    var status: Int32 = 0; waitpid(pid, &status, 0)
  }
}

/// Opens a listener, takes one client as the test's held client does, closes the listener,
/// then connects again. Counts the connects that succeed. `spawner` runs beside it.
func trial(_ label: String, iterations: Int, spawner: String?) {
  let stop = NSLock(); var done = false
  let spawnThread = spawner.map { how in
    Thread {
      while true {
        stop.lock(); let d = done; stop.unlock()
        if d { break }
        spawnTrue(how)
      }
    }
  }
  spawnThread?.start()
  var succeeded = 0
  var examples: [String] = []
  for _ in 0..<iterations {
    let (listener, port) = makeListener()
    let held = connectTo(port)
    let accepted: Int32 = held == nil ? -1 : accept(listener, nil, nil)
    close(listener)
    if let fd = connectTo(port) {
      succeeded += 1
      if examples.count < 3 { examples.append("\(port)") }
      close(fd)
    }
    if accepted >= 0 { close(accepted) }
    if let held { close(held) }
  }
  stop.lock(); done = true; stop.unlock()
  Thread.sleep(forTimeInterval: 0.2)
  print("DIAG210 LISTENER \(label) iterations=\(iterations) connect-after-close-succeeded=\(succeeded) ports=\(examples)")
}

setvbuf(stdout, nil, _IONBF, 0)
let n = Int(CommandLine.arguments.dropFirst().first ?? "2000") ?? 2000
trial("no-spawns", iterations: n, spawner: nil)
trial("Process-spawns", iterations: n, spawner: "Process")
trial("posix_spawn-cloexec-default-spawns", iterations: n, spawner: "posix_spawn-cloexec-default")
trial("posix_spawn-spawns", iterations: n, spawner: "posix_spawn")
