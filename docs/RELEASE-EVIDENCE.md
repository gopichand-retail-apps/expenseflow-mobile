# ExpenseFlow release evidence

## Source and test environment

November 28, 2026. The supplied checkout was on `main` with no commits, no configured remote and all 97 starting files untracked. There was no upstream `main` to incorporate. The starting tree SHA-256 was `f28f79d109a79728ae03af9ed7652839c25f9ae1c90da37d4302f1a875e48e7e`. This digest hashes each non-ignored untracked file using its sorted UTF-8 Git path, a NUL separator and its raw 32-byte SHA-256, then hashes the concatenated results. There is no commit SHA for the tested working tree.

The 85 build-input files under `lib/`, `android/`, `ios/` and `public/`, plus `pubspec.yaml` and `pubspec.lock`, hash to `035294a60b2ee8ce1e0281840f4bdacea6a00604e527cc1caf915b073a094727` by the same method. Both supplied handoff file hashes match their recorded provenance.

Windows 11 Home 10.0.26300 with Flutter 3.50.1 (`ae9b586f34`), Dart 3.14.0, JDK 17.0.19, Gradle 9.5.0, AGP 9.3.1, Android SDK 36 and NDK 28.2.13676358. Native tests use only the dedicated `ExpenseFlow_EFA_API35` profile with an isolated `.qa/recovery-avd/userdata.img` image. The emulator is Android 15 API 35, x86_64, 1080 × 2400. Airplane mode was enabled and Wi-Fi disabled. Every dataset is synthetic.

## Local verification

Run commands from the ExpenseFlow root with the documented Flutter SDK and Android SDK on the path. Set `ANDROID_HOME` to the SDK root for the Python witnesses.

| Command | Result |
| --- | --- |
| `flutter pub get --offline` | Pass. Added the pinned pure Dart `crypto` 3.0.8 digest dependency to the lockfile. |
| `flutter test --no-pub --reporter expanded` before implementation | Pass, 9 tests. |
| `flutter test --no-pub --reporter expanded test/ledger_pagination_test.dart` before fixing Retry | Expected failure. Requests after loading 100 rows were `null, 50, 100, null`. |
| `flutter analyze --no-pub` | Pass. |
| `flutter test --no-pub --coverage --reporter expanded` | Pass, 10 tests. The pagination regression retried `100` and displayed 105 distinct IDs. |
| `flutter test --no-pub -d emulator-5586 --reporter expanded integration_test` | Pass, 3 native tests. Tests cover legacy duplicate Save, exact integer amounts, rollback after a synthetic receipt insert failure, populated v1 upgrade, v1 backup import, mixed-currency exact recovery, receipt digest and cascade deletion. |
| `flutter build apk --debug --target-platform android-x64 --no-pub` | Pass. The debug APK includes the Flutter tooling network permission and is scoped to the synthetic emulator. |
| `python -u tools/verify_ef_a.py --serial 127.0.0.1:5587 --apk .qa/expenseflow-debug.apk` | Pass. Created one USD 12.34 purchase with 1,234 integer minor units and the original ID after force-stop and relaunch. |
| `flutter build appbundle --release --target-platform android-arm64` | Pass. The earlier attempt with `--no-pub` reused the generated debug integration-test plugin registrant and failed. Building with plugin regeneration fixed it. |
| `flutter build apk --release --target-platform android-x64 --build-number 2` | Pass. This debug-signed release-mode preview provides a higher-version local upgrade artifact for the x86_64 emulator. |

The integration source creates one configured USD book, two categories and three purchase IDs. The backup preserves the archived Travel category, USD 1,725, JPY 800 and EUR 123 minor units, the corrected expense at revision 3, business dates and UTC timestamps, and the attached PNG ID and bytes. The test compares every restored table after reopen. It cancels a preview and rejects a corrupted body. A trigger aborts the receipt insert after the book, categories and expenses have been inserted within the transaction. The fresh target remains empty and a later retry succeeds. A configured target rejects a second import. The selected CSV includes two exact IDs and escapes quoted formula-like merchant text.

The desktop Flutter coverage run recorded 409 of 1,008 instrumented lines (40.58%). The native integration and UI witness runs are separate. The shared coverage targets remain unverified for the changed code and OS transfer paths.

The 518-line SQLite repository keeps the transaction owners and their scoped reads in one place. The 405-line ledger page keeps its selection controls and pagination footer in the same widget as the list. Both exceed the rulebook's 400-line target.

The UI witnesses use `adb -P 5059 connect 127.0.0.1:5587` and set `ANDROID_ADB_SERVER_PORT=5059` to keep the emulator transport separate from other app sessions. The harness verifies the `ExpenseFlow_EFA_API35` console identity before operating. For the recovery witness, use `python -u tools/verify_recovery.py --serial 127.0.0.1:5587 --apk .qa/expenseflow-debug.apk --isolated-synthetic-install` after the EF-A witness. This witness uninstalls and reinstalls the isolated synthetic package. The witnessed run resumed individual steps while adjusting UIAutomator handling of field hints, picker list and grid labels, and picker launch timing. The exact resumed sequence is recorded below.

| Recovery witness command | Observed result |
| --- | --- |
| `python -u tools/verify_recovery.py --serial 127.0.0.1:5587 --apk .qa/expenseflow-debug.apk --isolated-synthetic-install` | Confirmed the correction and canceled a deletion. The script stopped at the Android grid item's accessibility label. |
| Same command with `--resume-after-correction` | Attached the synthetic PNG through DocumentsUI. The script stopped at the uppercase Save label in the CSV chooser. |
| Same command with `--resume-at-csv-picker` | Saved and parsed the selected CSV, approved the backup disclosure, saved the backup and verified its digest. A populated target preview refused import and a damaged backup left every row unchanged. Uninstalled and reinstalled the synthetic app. The script sent Back before the fresh picker opened. |
| Same command with `--resume-at-fresh-install` | Passed after retrying a UIAutomator exit 137. Canceled the picker and restore preview, force-stopped with the preview open, confirmed the empty setup on relaunch, restored from Downloads, and compared each table, receipt ID and image bytes after restart. |

The Android witness restored one USD expense with 1,725 integer minor units at revision 3, the original business date and matching book, category, expense and receipt IDs. The synthetic backup SHA-256 was `d8a90f5eaa9a135a88305ccbbcfb981eda61cdd49cb6656849efb4bb290ac788`. The chooser-to-ledger interval was 46.4 seconds including UIAutomator waits. This fixture lost zero committed rows at the exported checkpoint. The rollback test separately interrupted SQLite during a receipt insert. Device-scale timing, acceptable data loss and physical-device recovery remain open. Witness screenshots are local in `.qa/ef-a/` and `.qa/recovery-witness/`.

The release upgrade and deletion witness passed with `python -u -c "import sys; sys.path.insert(0,'tools'); from verify_recovery import Device, verify_release_upgrade; verify_release_upgrade(Device('127.0.0.1:5587'), 'build/app/outputs/flutter-apk/app-release.apk')"`. Force-stop from the blocked restore preview preserved the configured book. `adb install -r` upgraded the debug-signed test installation from versionCode 1 to 2. The release-mode preview reopened the USD 17.25 expense and attached receipt in airplane mode. After confirmed deletion, restarting the release-mode preview showed the same book with no expenses. Native SQLite verification separately confirms receipt cascade deletion.

## Backup and migration contract

Choose **Backup and restore** and explicitly choose a file destination. The version 1 envelope contains a SHA-256 digest of the exact UTF-8 JSON payload. The payload includes schema and currency exponent metadata, all rows and receipt data with its own SHA-256. It is readable and has no recovery password. The digest detects accidental damage. The owner controls copies and destination privacy. Retain a private copy off the original device when the purpose is device-loss recovery. The CSV is a reporting export.

Restore through the same screen on a fresh installation. The app stages an import in a temporary private database, checks types, business rules, references and receipt integrity, and previews the book, record counts and exact totals. Restore inserts all rows together in one transaction. An installation with an existing book can inspect the preview and refuses import. Old schema 1 data opens after the additive v2 migration. Schema 1 backups restore with an empty receipt table. Recovery from an incompatible binary is by a higher-version forward fix or by restoring an intact backup to a fresh compatible copy. Export and verify a backup before upgrading real data. The application caps backup size at 32 MiB and 50,000 logical rows. Agree device-scale recovery time and tolerable loss window with the owner before collecting real records. Entries since the last verified backup may need to be re-entered after device loss.

## Packaged preview evidence

| Artifact | SHA-256 |
| --- | --- |
| `build/app/outputs/bundle/release/app-release.aab` | `769c917de1ebd7a0e210d4c2c5e2b156024a73716460d82d421f1377f13b3307` |
| `.qa/expenseflow-debug.apk` | `359026c8fa4dac261edf3b726f48aef2c8cd3673f3e8e0e0dd0d52213104c972` |
| `build/app/outputs/flutter-apk/app-release.apk` | `ef90f2ba7fcd3fc3ff7aa237cc6cecd5f23e2abcd9b7f66e87e9929f4a7c42db` |

- `java -jar .qa/bundletool-all-1.18.3.jar validate --bundle=build/app/outputs/bundle/release/app-release.aab` passed. `dump manifest` reported `com.gopichandretailapps.expenseflow.it`, versionCode 1, versionName `0.1.0`, minimum API 24 and target API 36. The only requested permission was the AndroidX app-specific dynamic receiver protection. The final manifest disables automatic backup and names both exclusion resources. The bundle contains the Flutter app and engine libraries for ARM64. It has no integration-test plugin in the release registrant. [Bundletool 1.18.3](https://github.com/google/bundletool/releases/tag/1.18.3)
- `jarsigner -verify build/app/outputs/bundle/release/app-release.aab` verified the archive and reported self-signed, no-timestamp and streaming JAR manifest-order warnings. `keytool -printcert -jarfile build/app/outputs/bundle/release/app-release.aab` reported `CN=Android Debug` and certificate SHA-256 `AD:DE:D3:51:38:B7:CF:0C:0F:13:2D:91:C2:62:E6:7B:F2:A7:65:26:3C:73:DC:1D:1D:02:70:96:EB:B5:C7:3F`.
- `bundletool dump config` reported `PAGE_ALIGNMENT_16K`. `llvm-readelf --program-headers --wide` reported `0x10000` alignment for every LOAD segment in `libapp.so` and `libflutter.so`. `bundletool build-apks --mode=universal` produced a test APK, and `zipalign -c -P 16 -v 4 .qa/expenseflow-arm64-universal.apk` passed for both libraries. Runtime on a 16 KB ARM64 device remains pending.
- `aapt dump badging build/app/outputs/flutter-apk/app-release.apk` confirmed the same preview ID and target API, versionCode 2, x86_64 and only the app-specific dynamic receiver permission. `apksigner verify --print-certs build/app/outputs/flutter-apk/app-release.apk` verified the same Android Debug signer fingerprint. The resource table mapped the exclusion XMLs to `res/Qq.xml` and `res/4j.xml`. `aapt dump xmltree` confirmed root, database, file, preferences and external exclusions in legacy backup, cloud backup and device transfer rules.

## Production candidate and operating requirements

| Item | Local configuration or open requirement |
| --- | --- |
| Package and manifest | `com.gopichandretailapps.expenseflow.it` from `android/app/build.gradle.kts`, version `0.1.0+1`. Flutter sets target API 36. The source release manifest declares no Internet, camera or broad file permission. Private SQLite and staging live in the sandbox. Manifest backup and transfer settings apply to app-private data. |
| Signing | The release build type currently uses Android debug signing. The owner must confirm the permanent package and Play record and supply a protected upload-key configuration. Support Play App Signing, retain the public upload and app-signing certificate fingerprints, use a versionCode above the last upload, and capture the signed AAB SHA-256 and source revision. Keep signing files and passwords out of version control. [Play App Signing](https://support.google.com/googleplay/android-developer/answer/9842756) |
| Runtime | Build `flutter build appbundle --release --target-platform android-arm64` under the approved ID. Check the merged manifest and all library ABIs, target API 36+, packaged permissions, SDKs and 16 KB alignment. Exercise a signed install and upgrade from the intended track on a physical ARM64 phone, native file chooser and recovery in airplane mode, large text and TalkBack, and record observed network activity. [Target API](https://support.google.com/googleplay/android-developer/answer/11926878) · [16 KB support](https://developer.android.com/guide/practices/page-sizes) |
| Cost | Local processing, storage and testing add $0 incremental hosted cost. The app requires no backend, API calls, paid SDKs or quota. Public policy and support hosting need scoped authorization and an eligible verified $0 plan. |
| Privacy and review | Review the exact candidate SDK list and confirm Data safety against the delivered behavior. Prepare public HTTPS privacy and support links, reviewer access instructions for an offline fresh book, content rating, audience and real screenshots. The app has no account creation. [Data safety](https://support.google.com/googleplay/android-developer/answer/10787469) · [Account deletion](https://support.google.com/googleplay/android-developer/answer/13327111) |
| Support and rollout | The owner selects a support contact and recovery operator. After separate authorization, use an internal test track, then closed testing as applicable. Newer personal accounts may need at least 12 continuously opted-in testers for 14 days. Inspect pre-launch and Android vitals results with synthetic reproducible reports. Halt a failing staged rollout and issue a higher-version corrective build after verifying retained data. [Play test tracks](https://support.google.com/googleplay/android-developer/answer/14151465) |
| iOS | Source uses a private directory with backup exclusion and the native document chooser. Build, device transfer, file picker behavior, VoiceOver and signing require Xcode and an eligible physical device or simulator. |

Draft policy for owner review. ExpenseFlow stores purchase details, categories and optional JPEG/PNG receipt images in the private storage of your device. The app does not create accounts or send ledger data to the developer. It uses no analytics, ads or crash-reporting SDK. When you choose to export, a separate readable copy goes to the location you select using your device's file chooser. Manage copies and any synchronization through that location. Delete individual expenses and receipts in the app. To remove the whole local book, remove the app's data or uninstall it. Copies exported outside the app remain under your control. Before publication, supply the legal publisher name, privacy contact, effective date and approved support URL.

| Promotion stage | Status |
| --- | --- |
| Local verification | Synthetic development and Android emulator only. |
| Hosted staging | No hosted application service is needed. Public information pages await owner approval. |
| Play test track | Pending owner-approved ID, upload key, packaged candidate and physical-device checks. |
| Production | Pending test track evidence, Play requirements and explicit publication approval. |
