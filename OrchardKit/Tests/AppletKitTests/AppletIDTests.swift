import AppletKit
import Testing

@Suite
struct AppletIDTests {
  @Test(arguments: ["counter", "quotes", "a", "day-2", "x1"])
  func acceptsLowercaseIDs(rawValue: String) {
    #expect(AppletID(rawValue: rawValue)?.rawValue == rawValue)
  }

  @Test(arguments: [
    "",
    "Counter",
    "counTer",
    "1counter",
    "-counter",
    "my.counter",
    "my counter",
    "my/counter",
    "..",
    "caf\u{E9}",
    "cafe\u{301}",
    "counter\n",
  ])
  func rejectsIDsThatCannotBeHosts(rawValue: String) {
    #expect(AppletID(rawValue: rawValue) == nil)
  }
}
