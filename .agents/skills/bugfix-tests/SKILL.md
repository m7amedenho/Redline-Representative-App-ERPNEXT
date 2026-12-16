---
name: bugfix-tests
description: Reproduce and fix an approved Redline defect with regression tests.
---

Read AGENTS.md and docs/PROJECT_MAP.md first.

1. Find the issue in docs/ISSUES.md and distinguish evidence from unknowns.
2. After approval add a failing synthetic test under test/ or the matching backend test package.
3. Make the smallest scoped change. Run the focused test, flutter analyze and flutter test for mobile changes. Report backend checks and remaining gaps.
