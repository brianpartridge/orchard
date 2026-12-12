import PearCore
import Testing

@Suite struct TicketBodyTests {
  @Test func readsFormSections() {
    let body = TicketBody(
      markdown: """
        ### Epic

        #7

        ### Acceptance criteria

        - [ ] It works.

        ### Details

        - [ ] It is fast.

        ### Test plan

        `CounterTests`

        ### Notes for the implementer

        _No response_
        """
    )

    #expect(
      body.sections == [
        .epic: "#7",
        .acceptanceCriteria: "- [ ] It works.\n\n### Details\n\n- [ ] It is fast.",
        .testPlan: "`CounterTests`",
      ]
    )
  }

  @Test func readsWindowsLineEndings() {
    let body = TicketBody(markdown: "### Size\r\n\r\nM\r\n\r\n### Risk\r\n\r\nlow\r\n")

    #expect(body.sections == [.size: "M", .risk: "low"])
  }

  @Test func reportsAMissingTestPlan() {
    let body = TicketBody(
      markdown: """
        ### Acceptance criteria

        - [ ] It works.

        ### Test plan

        ### Modules touched

        pear
        """
    )

    #expect(body.missingSections == [.testPlan])
  }

  @Test(arguments: ["", "- [ ] ", "- [ ] \n- [ ] ", "-", "_No response_"])
  func reportsACriteriaFieldThatNobodyFilledIn(text: String) {
    let body = TicketBody(
      markdown: "### Acceptance criteria\n\n\(text)\n\n### Test plan\n\nTests\n\n### Modules touched\n\npear"
    )

    #expect(body.missingSections == [.acceptanceCriteria])
  }

  @Test func reportsModulesWithoutAName() {
    let body = TicketBody(sections: [.acceptanceCriteria: "One", .testPlan: "Tests", .modules: ","])

    #expect(body.missingSections == [.modules])
  }

  @Test func ignoresHeadingsInACodeBlock() {
    let body = TicketBody(markdown: "### Summary\n\n```\n### Test plan\n\nAn example\n```\n\n### Size\n\nS")

    #expect(body.sections[.testPlan] == nil)
    #expect(body.sections[.size] == "S")
  }

  @Test(arguments: ["pear, CI", "pear,CI,", "`pear`, `CI`.", "- pear\n- `CI`\n- pear"])
  func splitsModules(text: String) {
    #expect(TicketBody(sections: [.modules: text]).modules == ["pear", "CI"])
  }
}
