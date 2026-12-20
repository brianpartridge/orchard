# Counter

A list of named counters, each with a decrement button, its value and an increment button. The spec is section 4 of [`0000-orchard-and-pear-programming.md`](../../../../docs/specs/0000-orchard-and-pear-programming.md#counter-counter).

This is the skeleton: the tile, an empty list that says "No counters yet", and the root link. The database, the screens and the other links come in later tickets of epic #7.

| | |
| --- | --- |
| Id | `counter` |
| Tile | Counter, `plus.forwardslash.minus`, orange |
| Platforms | iPhone, iPad and Mac |
| Capabilities | None |
| Notification budget | 0 |
| Background tasks | None |
| iCloud sync | No |

## Routes

| Link | Route | Opens |
| --- | --- | --- |
| `orchard://counter` | `CounterRoute.root` | The list of counters |

Any other path is not recognised, so the shell shows the "Link not recognised" banner.

## Data kept

None yet. Ticket #42 adds `counter.sqlite` in Counter's sandbox directory.
