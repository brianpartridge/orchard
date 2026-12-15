import AppletKit
import Foundation
import Testing
import URLRouting

@Suite
struct DeepLinkTests {
  @Test
  func parsesTheLauncher() throws {
    let url = try #require(URL(string: "orchard://"))

    #expect(DeepLink(url: url) == .launcher)
  }

  @Test
  func splitsTheAppletFromItsPath() throws {
    let root = try #require(URL(string: "orchard://counter"))
    let new = try #require(URL(string: "orchard://counter/new?title=Coffee"))

    #expect(DeepLink(url: root) == .applet("counter", URLRequestData()))
    #expect(
      DeepLink(url: new) == .applet("counter", URLRequestData(path: "new", query: ["title": ["Coffee"]]))
    )
  }

  @Test(arguments: [
    "orchard://",
    "orchard://counter",
    "orchard://counter/new?title=Coffee",
    "orchard://quotes/day/2026-12-11",
    "orchard://counter/new?title=Flat%20white",
  ])
  func printsWhatItParsed(link: String) throws {
    let url = try #require(URL(string: link))

    #expect(DeepLink(url: url)?.url?.absoluteString == link)
  }

  @Test
  func printsOnlyThePathAndQuery() throws {
    var request = URLRequestData(path: "new", query: ["title": ["Coffee"]])
    request.scheme = "https"
    request.user = "brian"
    request.password = "secret"
    request.host = "example.com"
    request.port = 8080
    request.fragment = "top"
    let url = try #require(DeepLink.applet("counter", request).url)

    #expect(url.absoluteString == "orchard://counter/new?title=Coffee")
    #expect(
      DeepLink(url: url) == .applet("counter", URLRequestData(path: "new", query: ["title": ["Coffee"]]))
    )
  }

  @Test(arguments: ["https://counter", "orchard-smoke-1://counter", "counter"])
  func rejectsAnotherScheme(link: String) throws {
    let url = try #require(URL(string: link))

    #expect(DeepLink(url: url) == nil)
  }

  @Test(arguments: ["orchard://Counter", "orchard://1counter", "orchard://my_counter", "orchard:///new"])
  func rejectsABadAppletID(link: String) throws {
    let url = try #require(URL(string: link))

    #expect(DeepLink(url: url) == nil)
  }

  @Test(arguments: [
    "orchard://counter/new#title",
    "orchard://counter:8080/new",
    "orchard://brian@counter/new",
    "orchard://?title=Coffee",
  ])
  func rejectsPartsThatNoAppletSees(link: String) throws {
    let url = try #require(URL(string: link))

    #expect(DeepLink(url: url) == nil)
  }
}
