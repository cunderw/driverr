import Testing
@testable import DriverrCore

@Suite("PortEntry")
struct PortEntryTests {
  @Test("a port in range is read, with spaces at either end ignored")
  func readsAPort() {
    #expect(PortEntry.port(from: "3000") == 3000)
    #expect(PortEntry.port(from: " 5173 ") == 5173)
    #expect(PortEntry.port(from: "1") == 1)
    #expect(PortEntry.port(from: "65535") == 65535)
  }

  @Test("zero, a port above 65535 and anything that is not digits are refused")
  func refusesWhatIsNotAPort() {
    for text in ["", " ", "0", "65536", "99999999999999999999", "-1", "+80", "30 00", "3e3", "８０"] {
      #expect(PortEntry.port(from: text) == nil, "\(text)")
    }
  }
}
