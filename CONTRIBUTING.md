# Contributing

Board reports and clear bug reports help most. Use the [issue forms](https://github.com/cryptoxinu/coastal-app-store/issues/new/choose). Everything here is public, so leave out serial numbers, addresses, ride maps and health data. Security problems go through [SECURITY.md](SECURITY.md).

## Changing the code

1. Open an issue first if the change is more than a small fix. The [roadmap](docs/ROADMAP.md) says what is planned.
2. [Build the app](docs/BUILDING.md) and match the code around your change.
3. Add a test that failed before a bug fix. Rules both apps share are tested from `shared/vectors`.
4. For screens, follow [DESIGN.md](docs/DESIGN.md) and attach pictures from the demo.
5. Run `python3 tools/ci/public_check.py`, then open a pull request that says what changed and how you tested it.

[AGENTS.md](AGENTS.md) has the full rules, for people as well as coding agents.

## Rules that don't bend

- Coastal reads from a board and doesn't change settings. A pull request that turns on a control needs a named physical test of that exact model, firmware and setting, and a review by someone else.
- Say what you tested on. A simulator or the demo doesn't prove that a real board works.
- No accounts, ads, tracking, paid services or keys.
- Nothing private in a commit, including in pictures. A commit can't be fully taken back.

By opening a pull request you accept what the [source terms](TERMS.md) say about contributions.
