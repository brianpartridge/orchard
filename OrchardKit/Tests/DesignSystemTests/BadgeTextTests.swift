import DesignSystem
import Testing

@Suite
struct BadgeTextTests {
  @Test
  func showsNothingForZero() {
    #expect(BadgeText.text(for: 0) == nil)
  }

  @Test
  func showsNothingForANegativeCount() {
    #expect(BadgeText.text(for: -3) == nil)
  }

  @Test(arguments: [(1, "1"), (9, "9"), (42, "42"), (99, "99")])
  func showsCountsUpTo99AsTheyAre(count: Int, text: String) {
    #expect(BadgeText.text(for: count) == text)
  }

  @Test(arguments: [100, 101, 1_000, Int.max])
  func showsLargeCountsAs99Plus(count: Int) {
    #expect(BadgeText.text(for: count) == "99+")
  }
}
