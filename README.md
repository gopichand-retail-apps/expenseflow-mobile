# ExpenseFlow

ExpenseFlow is a private Flutter ledger for one operator. Record and correct purchases, attach receipt images, review monthly totals by currency, and export selected expenses. SQLite stores exact integer minor units and business dates.

## Local preview

Use a private, screen-locked device profile and synthetic records for testing. Choose a default book currency from USD, EUR, and JPY. Each expense can use any of those currencies. Money input uses a decimal point. Purchases live in app-private SQLite.

Open **Backup and restore** to save a versioned backup in a location you control. The file is readable and includes attached receipts. A fresh installation can preview and restore it before creating a book. Clearing app data or uninstalling removes the local book. Keep a private copy of the backup before either operation.

In **Monthly review**, choose a month and optionally enter part of a merchant name. Open a currency or category total to see its expenses, then choose **Export filtered month and currency** to include every matching page. The preview shows amounts and row counts before the file picker opens. Use **Export selected** for hand-picked purchases.

## Run and verify

Use Flutter 3.50.1 with Dart 3.14.0. The Android build uses JDK 17 and Android SDK 36. Run from this directory.

```powershell
flutter doctor -v
flutter pub get --enforce-lockfile
flutter analyze
flutter test
flutter test integration_test -d emulator-5586
flutter build apk --debug --target-platform android-x64
```

For native acceptance, verify that `emulator-5586` is `ExpenseFlow_EFA_API35`, turn on airplane mode and disable Wi-Fi. Launch the APK and create a synthetic book and category. Record `12.34 USD`, attempt a rapid repeat of Save, force-stop the app, and reopen it from the launcher. One row must contain 1,234 minor units and retain its original ID. Use the [acceptance record](docs/10-PROGRESS-AND-HANDOFF.md) for the exact checks and results.

Android defaults to the `it` flavor and its isolated package. The `store` flavor has a release variant. Build it with `flutter build appbundle --flavor store --release --target-platform android-arm64 --build-number <versionCode>` after loading the owner-approved application ID, prior Play versionCode and upload signing configuration into the build process. See the configuration contract and release checks in [release evidence](docs/RELEASE-EVIDENCE.md).

## Implementation and evidence

- [Architecture and data boundaries](docs/03-ARCHITECTURE.md)
- [Acceptance and remaining gates](docs/10-PROGRESS-AND-HANDOFF.md)
- [Native build evidence](docs/RELEASE-EVIDENCE.md)
- [Flutter learning walkthrough](docs/learning/05-VERTICAL-SLICE-WALKTHROUGH.md)
- [Approved ExpenseFlow V3 handoff](docs/handoff/05_FLUTTER_EXPENSEFLOW.md)
