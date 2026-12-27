import AppletKit
import ComposableArchitecture
import Foundation
import SQLiteData
import Testing

@testable import Platform
@testable import QuotesApplet

/// Quotes' Settings: the switch, the permission, and the time. The tests of
/// the window run the root, on the in-memory notification center that
/// Platform's own tests use.
@MainActor
@Suite
struct QuotesSettingsTests {
  let newYork = TimeZone(identifier: "America/New_York")!
  let center = InMemoryNotificationCenter()
  /// Quotes' key-value suite, kept for the whole test.
  let suite = quotesKeyValueStore()
  let database: DatabaseQueue
  let clock = TestClock<Duration>()
  /// How many times Settings asked for permission.
  let questions = LockIsolated(0)
  /// How many times Settings opened iOS Settings.
  let settingsOpened = LockIsolated(0)
  /// Noon on 11 December in New York, after that day's delivery at 08:00.
  let noon: Date

  init() throws {
    database = try migratedDatabase()
    noon = try .utc("2026-12-11T17:00:00.000")
  }

  func time(_ hour: Int, _ minute: Int) throws -> DeliveryTime {
    try #require(DeliveryTime(hour: hour, minute: minute))
  }

  func stored() -> DeliverySettings {
    suite.value(forKey: DeliverySettings.key, default: DeliverySettings())
  }

  /// The shell's context, where the user answers `granted`.
  func context(granted: Bool) -> AppletContext {
    var context = AppletContext()
    context.requestNotificationPermission = { [questions] in
      questions.withValue { $0 += 1 }
      return granted
    }
    context.openSystemSettings = { [settingsOpened] in
      settingsOpened.withValue { $0 += 1 }
    }
    return context
  }

  func makeSettingsStore(
    _ state: SettingsFeature.State = SettingsFeature.State(),
    granted: Bool
  ) -> TestStoreOf<SettingsFeature> {
    TestStore(initialState: state) {
      SettingsFeature()
    } withDependencies: {
      $0.appletContext = context(granted: granted)
      $0.continuousClock = clock
      $0.keyValueStore = suite
    }
  }

  /// What Quotes' scope gives the root and the scheduler.
  func scope(_ dependencies: inout DependencyValues) {
    dependencies.appletContext = context(granted: true)
    dependencies.continuousClock = clock
    dependencies.keyValueStore = suite
    dependencies.notifications = .live(
      for: QuotesApplet.manifest,
      center: center.center,
      turn: NotificationTurn()
    )
    dependencies.defaultDatabase = database
    dependencies.quotesDatabaseStatus = .open
    dependencies.date.now = noon
    dependencies.calendar = Calendar(identifier: .gregorian)
    dependencies.timeZone = newYork
    dependencies.uuid = .incrementing
    dependencies.quoteProvider.quotes = { [persuasion] in [persuasion] }
    dependencies.withRandomNumberGenerator = WithRandomNumberGenerator(SeededGenerator(seed: 0))
  }

  let persuasion = Quote(
    id: "austen-persuasion-01",
    text: "We none of us expect to be in smooth water all our days.",
    author: "Jane Austen",
    work: "Persuasion",
    year: 1817,
    source: "https://www.gutenberg.org/ebooks/105.html.images"
  )

  /// The id of today's row, which ``saveTodaysRow()`` makes.
  let todaysRowID = UUID(100)

  /// Saves today's row before the test, so Today makes none while the window
  /// fills, and the ids of the rows do not depend on which effect runs first.
  func saveTodaysRow() async throws {
    let row = Delivery(
      id: todaysRowID,
      date: "2026-12-11",
      quoteID: persuasion.id,
      scheduledAt: try .utc("2026-12-11T13:00:00.000")
    )
    try await database.write { db in try Delivery.insert { row }.execute(db) }
  }

  /// What Today shows on 11 December, with today's row.
  func todaysPage(isMorningQuoteOn: Bool) throws -> TodayFeature.Page {
    TodayFeature.Page(
      day: try #require(QuoteDay("2026-12-11")),
      isToday: true,
      isMorningQuoteOn: isMorningQuoteOn,
      entry: TodayFeature.Entry(deliveryID: todaysRowID, quote: persuasion, isFavorite: false)
    )
  }

  func makeRootStore(
    _ settings: DeliverySettings,
    today: TodayFeature.State = TodayFeature.State()
  ) -> TestStoreOf<RootFeature> {
    TestStore(
      initialState: RootFeature.State(
        databaseStatus: .open,
        settings: SettingsFeature.State(settings: settings),
        today: today
      )
    ) {
      RootFeature()
    } withDependencies: {
      scope(&$0)
    }
  }

  @Test
  func theScreenReadsTheSettings() async throws {
    try suite.set(DeliverySettings(isOn: true, time: time(7, 15)), forKey: DeliverySettings.key)
    let store = makeSettingsStore(granted: true)

    await store.send(.view(.task)) {
      $0.settings = DeliverySettings(isOn: true, time: try self.time(7, 15))
    }
    #expect(store.state.isSwitchOn)
  }

  @Test
  func turningOnAsksForPermission() async {
    let store = makeSettingsStore(granted: true)
    await store.send(.view(.task)) {
      $0.settings = DeliverySettings()
    }

    await store.send(.view(.isOnChanged(true))) {
      $0.isAskingPermission = true
    }
    // The switch shows on while the user answers, and nothing is saved yet.
    #expect(store.state.isSwitchOn)
    await store.receive(\.permissionAnswered) {
      $0.isAskingPermission = false
      $0.settings?.isOn = true
    }
    await store.receive(\.delegate.deliverySettingsChanged)

    #expect(questions.value == 1)
    #expect(stored() == DeliverySettings(isOn: true))
  }

  @Test
  func aDenialTurnsItOff() async {
    let store = makeSettingsStore(granted: false)
    await store.send(.view(.task)) {
      $0.settings = DeliverySettings()
    }

    await store.send(.view(.isOnChanged(true))) {
      $0.isAskingPermission = true
    }
    await store.receive(\.permissionAnswered) {
      $0.isAskingPermission = false
      $0.isPermissionDenied = true
    }
    #expect(!store.state.isSwitchOn)
    #expect(stored() == DeliverySettings())

    await store.send(.view(.openSystemSettingsButtonTapped)).finish()
    #expect(settingsOpened.value == 1)
  }

  @Test
  func aSecondOnAfterADenialAsksAgain() async {
    let store = makeSettingsStore(
      SettingsFeature.State(settings: DeliverySettings(), isPermissionDenied: true),
      granted: false
    )

    await store.send(.view(.isOnChanged(true))) {
      $0.isAskingPermission = true
    }
    await store.receive(\.permissionAnswered) {
      $0.isAskingPermission = false
    }

    #expect(questions.value == 1)
    #expect(stored() == DeliverySettings())
  }

  @Test
  func returningFromSettingsChecksAgain() async {
    let store = makeSettingsStore(
      SettingsFeature.State(settings: DeliverySettings(), isPermissionDenied: true),
      granted: true
    )

    // Leaving for iOS Settings checks nothing.
    await store.send(.view(.scenePhaseChanged(.inactive)))
    await store.send(.view(.scenePhaseChanged(.background)))
    #expect(questions.value == 0)

    await store.send(.view(.scenePhaseChanged(.active)))
    await store.receive(\.permissionAnswered) {
      $0.isPermissionDenied = false
      $0.settings?.isOn = true
    }
    await store.receive(\.delegate.deliverySettingsChanged)

    #expect(questions.value == 1)
    #expect(stored() == DeliverySettings(isOn: true))
  }

  @Test
  func returningStillDeniedChangesNothing() async {
    let store = makeSettingsStore(
      SettingsFeature.State(settings: DeliverySettings(), isPermissionDenied: true),
      granted: false
    )

    await store.send(.view(.scenePhaseChanged(.active)))
    await store.receive(\.permissionAnswered)

    #expect(stored() == DeliverySettings())
  }

  @Test
  func theForegroundAsksNothingWithoutADenial() async {
    let store = makeSettingsStore(SettingsFeature.State(settings: DeliverySettings()), granted: true)

    await store.send(.view(.scenePhaseChanged(.active)))
    await store.send(.view(.task))

    #expect(questions.value == 0)
  }

  @Test
  func reopeningSettingsAfterADenialChecksAgain() async {
    let store = makeSettingsStore(
      SettingsFeature.State(settings: DeliverySettings(), isPermissionDenied: true),
      granted: true
    )

    await store.send(.view(.task))
    await store.receive(\.permissionAnswered) {
      $0.isPermissionDenied = false
      $0.settings?.isOn = true
    }
    await store.receive(\.delegate.deliverySettingsChanged)
  }

  @Test
  func aNewTimeFillsTheWindow() async throws {
    try suite.set(DeliverySettings(isOn: true), forKey: DeliverySettings.key)
    try await saveTodaysRow()
    let store = makeRootStore(DeliverySettings(isOn: true))

    // The wheel spins past 07:00 to 07:30. Only the last time is saved, half
    // a second after it stops.
    await store.send(.settings(.view(.timeChanged(try time(7, 0).pickerDate)))) {
      $0.settings.settings?.time = try self.time(7, 0)
    }
    await clock.advance(by: .milliseconds(300))
    await store.send(.settings(.view(.timeChanged(try time(7, 30).pickerDate)))) {
      $0.settings.settings?.time = try self.time(7, 30)
    }
    await clock.advance(by: .milliseconds(499))
    #expect(stored().time == .default)
    #expect(center.pending.isEmpty)

    await clock.advance(by: .milliseconds(1))
    await store.receive(\.settings.delegate.deliverySettingsChanged)
    await store.receive(\.today.deliverySettingsChanged)
    await store.receive(\.today.loaded) {
      $0.today.page = try self.todaysPage(isMorningQuoteOn: true)
    }
    await store.finish()

    #expect(stored() == DeliverySettings(isOn: true, time: try time(7, 30)))
    #expect(center.pending.count == 14)
    #expect(center.pending.map(\.dateComponents?.hour) == Array(repeating: 7, count: 14))
    #expect(center.pending.map(\.dateComponents?.minute) == Array(repeating: 30, count: 14))
  }

  @Test
  func aSettingThatIsNotSavedGoesBack() async throws {
    let newTime = try time(7, 30)
    let store = TestStore(initialState: SettingsFeature.State(settings: DeliverySettings(isOn: true))) {
      SettingsFeature()
    } withDependencies: {
      $0.continuousClock = clock
      // A store outside an applet's scope reports an issue and throws on each write.
      $0.keyValueStore = .unscoped
    }

    // The save runs in the effect that this send starts, so the send is inside
    // too. Only the store's own issue is known, so a failure of the test store
    // still fails the test.
    await withKnownIssue {
      await store.send(.view(.timeChanged(newTime.pickerDate))) {
        $0.settings?.time = newTime
      }
      await clock.advance(by: SettingsFeature.timeSettleDelay)
      await store.receive(\.settingsNotSaved) {
        // The unscoped store reads as the default, so the screen shows what is stored.
        $0.settings = DeliverySettings()
      }
    } matching: { issue in
      issue.description.contains("outside an applet's dependency scope")
    }
  }

  @Test
  func theSameTimeSavesNothing() async throws {
    let store = makeSettingsStore(
      SettingsFeature.State(settings: DeliverySettings(isOn: true)),
      granted: true
    )

    await store.send(.view(.timeChanged(DeliveryTime.default.pickerDate)))
  }

  @Test
  func turningOffCancels() async throws {
    try suite.set(DeliverySettings(isOn: true), forKey: DeliverySettings.key)
    try await withDependencies {
      scope(&$0)
    } operation: {
      try await DeliveryScheduler.fillWindow()
    }
    #expect(center.pending.count == 14)
    try await saveTodaysRow()
    let store = makeRootStore(
      DeliverySettings(isOn: true),
      today: TodayFeature.State(page: try todaysPage(isMorningQuoteOn: true))
    )

    await store.send(.settings(.view(.isOnChanged(false)))) {
      $0.settings.settings?.isOn = false
    }
    await store.receive(\.settings.delegate.deliverySettingsChanged)
    // Today, under Settings, now says that the morning quote is off.
    await store.receive(\.today.deliverySettingsChanged)
    await store.receive(\.today.loaded) {
      $0.today.page = try self.todaysPage(isMorningQuoteOn: false)
    }
    await store.finish()

    #expect(stored() == DeliverySettings(isOn: false))
    #expect(center.pending.isEmpty)
    #expect(questions.value == 0)
  }

  @Test
  func turningOffWhileAskingStopsTheQuestion() async {
    let answer = AsyncStream.makeStream(of: Bool.self)
    let store = TestStore(initialState: SettingsFeature.State(settings: DeliverySettings())) {
      SettingsFeature()
    } withDependencies: {
      $0.appletContext.requestNotificationPermission = {
        for await granted in answer.stream { return granted }
        return false
      }
      $0.keyValueStore = suite
    }

    await store.send(.view(.isOnChanged(true))) {
      $0.isAskingPermission = true
    }
    await store.send(.view(.isOnChanged(false))) {
      $0.isAskingPermission = false
    }
    answer.continuation.yield(true)
    answer.continuation.finish()
    await store.finish()

    #expect(stored() == DeliverySettings())
  }

  @Test(arguments: [(0, 0), (8, 0), (23, 59), (2, 30)])
  func thePickerKeepsTheTime(hour: Int, minute: Int) throws {
    let time = try time(hour, minute)

    #expect(DeliveryTime(pickerDate: time.pickerDate) == time)
  }
}
