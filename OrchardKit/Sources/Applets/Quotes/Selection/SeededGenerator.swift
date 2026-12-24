/// A random number generator that starts from a seed, so the same seed always
/// gives the same numbers. Swift's own generator takes no seed.
///
/// The method is SplitMix64, by Sebastiano Vigna. Never change it, or the
/// shuffle of a new round would differ between two builds with the same seed.
struct SeededGenerator: RandomNumberGenerator, Sendable {
  private var state: UInt64

  init(seed: UInt64) {
    self.state = seed
  }

  mutating func next() -> UInt64 {
    state &+= 0x9E37_79B9_7F4A_7C15
    var z = state
    z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
    z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
    return z ^ (z >> 31)
  }

  /// A number in `0..<bound`, from the high half of a 128-bit product.
  ///
  /// Swift's `random(in:using:)` and `shuffle(using:)` do not promise to keep
  /// their method, so the shuffle uses this instead.
  mutating func next(below bound: Int) -> Int {
    precondition(bound > 0, "The bound must be positive")
    return Int(UInt64(bound).multipliedFullWidth(by: next()).high)
  }

  /// `elements` in an order that depends only on the seed: a Fisher–Yates
  /// shuffle with ``next(below:)``.
  mutating func shuffled<Element>(_ elements: [Element]) -> [Element] {
    var elements = elements
    var index = elements.count - 1
    while index > 0 {
      elements.swapAt(index, next(below: index + 1))
      index -= 1
    }
    return elements
  }
}
