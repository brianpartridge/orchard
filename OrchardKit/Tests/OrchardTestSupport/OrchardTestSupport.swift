// Helpers that more than one test target uses. They return values and never
// import Testing, so each test decides what to expect:
//
// - `schemaViolations(in:)` checks an applet's schema against CloudKit's rules.
// - `ShippedSchema` is the database of an earlier version, as SQL text.
// - `shippedSchemaProblems(_:migrator:configuration:)` checks the migrations against it.
// - `zipEntries(at:)` and `zipModes(at:)` read the zips that Platform writes.
