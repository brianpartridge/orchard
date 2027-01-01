# Applets

Every applet in Orchard, newest last. Each row links to the applet's own README, which lists its routes, data and capabilities.

| Id | Name | Spec | Platforms | Notification budget | Background tasks | iCloud sync |
| --- | --- | --- | --- | --- | --- | --- |
| [`counter`](../OrchardKit/Sources/Applets/Counter/README.md) | Counter | [0000, section 4](specs/0000-orchard-and-pear-programming.md#counter-counter) | iPhone, iPad, Mac | 0 | None | `counters` |
| [`quotes`](../OrchardKit/Sources/Applets/Quotes/README.md) | Quotes | [0000, section 4](specs/0000-orchard-and-pear-programming.md#quote-of-the-day-quotes) | iPhone, iPad, Mac | 14 | `refresh` | `favorites` only |
| [`homekitbrowser`](../OrchardKit/Sources/Applets/HomeKitBrowser/README.md) | HomeKit Browser | [0002](specs/0002-homekit-browser.md) | iPhone, iPad, Mac | 0 | None | No |
| [`comfortzone`](../OrchardKit/Sources/Applets/ComfortZone/README.md) | Comfort Zone | [0003](specs/0003-comfort-zone.md) | iPhone, iPad, Mac | 0 | None | `presets`, `favoriteZones` |
