# Project rules

Read [the map](docs/PROJECT_MAP.md) and [audit](docs/ISSUES.md) first. Audit only until implementation is approved. Preserve existing Git changes. Keep secrets and production records out of commands, logs, fixtures and docs. Mark unverified behavior unknown.

After approval, use flutter pub get, flutter analyze and flutter test from the root. Use flutter run only with a test device and isolated test site. Run backend tests from an isolated bench with bench --site <test-site> run-tests --app red_app. Verify the backend revision first.

Keep permissions server-side. Test offline replay and interrupted writes. Never clear real queues or edit generated Drift files manually.
