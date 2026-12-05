# ExpenseFlow

ExpenseFlow is a private, offline Flutter expense book for a single shop owner or assigned device operator. It keeps every purchase in exact integer minor units alongside its business date, category, revision, and optional receipt image so month-end totals are defensible and backed by proof.

The app runs completely offline from first launch with no server, account, sign-in, or network permission.

## Screens from the running app

| Purchase with attached receipt | Monthly breakdown split by currency | Restore preview on fresh install |
| --- | --- | --- |
| ![Expense detail screen showing USD 10.34 for Corner Paper Supply on 2026-11-10 under Supplies with a paper receipt image preview and Replace receipt image, Remove receipt, and Delete expense actions](docs/images/expense-receipt.png) | ![Monthly review screen for 2026-11 showing USD 10.34 under Supplies and JPY 900 under Transit in separate currency cards with drill-down links](docs/images/monthly-review.png) | ![Restore preview dialog showing Main Street Shop, Book currency USD, 2 expenses, 2 categories, 1 receipts, JPY 900, USD 10.34, Cancel, and Restore book](docs/images/restore-preview.png) |
| *Detail view confirms the corrected amount (`USD 10.34`), category, and stored receipt image.* | *Totals never mix currencies; each currency and category drills down to its exact rows.* | *Backup validation reads all frames and digests before previewing counts and totals.* |

<details>
<summary>Ledger list view after recording mixed-currency purchases</summary>

![Ledger list screen for Main Street Shop showing Metro Rail Pass JPY 900 and Corner Paper Supply USD 10.34 with export selection checkboxes and Record expense button](docs/images/ledger-home.png)

</details>

## Who it is for and what decision it improves

A retail owner buying supplies or transit passes during a shift needs two things at month end:

1. **Exact currency-separated totals** that do not drift from floating-point rounding or silent currency mixing (`USD`, `EUR`, and `JPY` stay separate).
2. **Traceable receipts and corrections** so changing a purchase keeps its stable ID, increments its revision, preserves archived historical category names, and keeps the supporting JPEG or PNG receipt image inside the book.

## First task walkthrough on shift

1. **Create or restore a book (airplane mode works).** Launch ExpenseFlow on a screen-locked, private device profile. Enter a book name (for example `Main Street Shop`), choose a default book currency (`USD`, `EUR`, or `JPY`), and enter a first category (`Supplies`), then tap **Create book**. The app opens an empty ledger (`Your book is empty`) with **Record expense**.
2. **Record a purchase and attach its receipt.** Tap **Record expense**, enter the amount using a decimal point for `USD`/`EUR` (`12.34`) or whole units for `JPY` (`900`), verify the `YYYY-MM-DD` business date, choose category and merchant, and tap **Save on this device**. The app navigates to **Expense** showing **Saved on this device**, the committed amount, date, and category. Tap **Attach receipt image** to pick a JPEG or PNG (up to 8 MiB and 16 megapixels) through the system document picker.
3. **Correct an entry or manage categories.** From **Expense**, tap **Edit expense**, adjust the amount (for example `12.34` to `10.34`), tap **Save on this device**, and confirm **Save correction**. To retire a category without breaking old purchases, open **Categories** from the top bar and archive it; historical rows keep the archived label while new entries only offer active categories.
4. **Review month-end totals and export.** Tap **Monthly review** in the top bar, enter `YYYY-MM` (and an optional merchant substring), and tap **Apply filters**. Open a currency card (`View all USD expenses`) or category row to inspect matching rows in the ledger, then tap **Export filtered month and currency** (or check individual rows and tap **Export selected (N)**).
5. **Confirm whether a file saved or was canceled.** Every CSV export or recovery backup opens an explicit consent preview before launching the system file chooser.
   - **Saved:** CSV displays a **`CSV saved`** snackbar; recovery backup displays **`Backup saved`** on the **Backup and restore** screen.
   - **Canceled:** Canceling the confirmation dialog or backing out of the system file chooser reports **`Transfer canceled.`** and writes nothing.
   - **Interrupted:** If Android destroys the activity while the picker is open, relaunching shows **`File transfer interrupted`** and sweeps abandoned temporary files.

## Services, storage, and configuration

| Area | Runtime detail |
| --- | --- |
| **Client** | Native Flutter app targeting Android (min API 24, target API 36) and iOS. Release Android manifests declare no `INTERNET`, camera, or broad storage permissions. |
| **Required services** | **None.** Local SQLite owns all reads and writes; the host OS provides only the system document chooser (`ACTION_OPEN_DOCUMENT`/`ACTION_CREATE_DOCUMENT` on Android; `UIDocumentPickerViewController` on iOS). |
| **Operator** | Single owner or assigned operator on a private, screen-locked device profile. |
| **Where data lives** | Private SQLite database `expenseflow.sqlite` (Android app databases directory; iOS `Application Support/ExpenseFlowLedger/` with `isExcludedFromBackup = true`) and transient transfer staging (`expenseflow-transfer/transfer-*`). Android `allowBackup="false"`, `backup_rules.xml`, and `data_extraction_rules.xml` exclude app data from OS cloud backup and device transfer. |
| **Configuration** | `public/expenseflow.model.json` supplies all authored `en-US` UI copy and validation messages (validated at startup by `LedgerCopy.decode`). Android `android/app/build.gradle.kts` defines the default `it` preview flavor (`com.gopichandretailapps.expenseflow.it`) and release-only `store` flavor configured via `EXPENSEFLOW_STORE_APPLICATION_ID`, `EXPENSEFLOW_STORE_LAST_VERSION_CODE`, `EXPENSEFLOW_STORE_KEYSTORE`, `EXPENSEFLOW_STORE_KEY_ALIAS`, `EXPENSEFLOW_STORE_KEYSTORE_PASSWORD`, `EXPENSEFLOW_STORE_KEY_PASSWORD`, and `EXPENSEFLOW_STORE_CERT_SHA256`. |
| **Startup order & health** | Loads `public/expenseflow.model.json` -> sweeps abandoned `expenseflow-transfer/transfer-*` directories -> opens `expenseflow.sqlite` with `PRAGMA foreign_keys = ON` and `PRAGMA secure_delete = ON` (applying schema v2 or upgrading v1 -> v2) -> consumes interrupted Android transfer state -> renders `SetupPage` or `LedgerPage`. If opening fails, the startup screen preserves on-device files and offers **Retry**. |

## Files leaving the device, confidentiality, and recovery

| Export type | Contents and exclusions | Who can read it and integrity |
| --- | --- | --- |
| **CSV export** (`expenseflow-selection.csv` or `expenseflow-YYYY-MM-CUR.csv`) | 8 columns: `id,business_date,merchant,category,currency,amount,minor_units,note`. Excludes `book_id`, `category_id`, `revision`, and all receipt bytes. Quotes fields and prefixes formula-like values (`=`, `+`, `-`, `@`, full-width variants, leading tab/CR/LF) with `'`. | **Plaintext UTF-8 CSV.** Anyone with access to the chosen file or folder can read it. |
| **Recovery backup** (`expenseflow-YYYY-MM-DD.efbackup`, V2 format) | Binary-framed stream (`ExpenseFlow Backup 2\n`) holding the book, all categories (active and archived), all expenses (IDs, dates, currency, minor units, revisions, timestamps), and raw JPEG/PNG receipt bytes, ending with a 32-byte SHA-256 checksum. | **Readable, unencrypted file.** ExpenseFlow has no password or encryption secret; the SHA-256 digest detects accidental damage or truncation, not unauthorized access. Save backups only to a destination you control. |

**Recovering from a lost or wiped device:** Clearing app data or uninstalling ExpenseFlow erases `expenseflow.sqlite`. To recover on a fresh installation:

1. Keep an off-device copy of your latest `.efbackup` file before trouble occurs (entries created after that backup must be re-entered).
2. On the new installation's setup screen, tap **Backup and restore** -> **Choose backup to restore** and select the `.efbackup` file.
3. ExpenseFlow validates every frame, digest, schema rule, foreign key, and receipt image inside isolated temporary storage before showing **Restore preview**.
4. Confirm the book name, currency, record counts, and currency totals match, then tap **Restore book**. Existing configured books can preview an archive for inspection, while **Restore book** remains blocked so two books never silently merge.

## Integrations: available vs. proposed

- **Available today:** User-initiated CSV reporting export and user-initiated V2 backup / V1+V2 restore through the native document chooser. Nothing is transmitted automatically or in the background.
- **Proposed (not implemented in this edition):**
  - **Optional accounting import mapping:** Importing ExpenseFlow data into an external accounting ledger requires `book_id`, `expense_id`, `business_date`, `category` (`category_id`), `currency`, `minor_units`, and `revision`. Today's 8-column CSV omits `book_id`, `category_id`, and `revision`, and sibling portfolio services (`FinCore` and `RetailPulse`) do not yet expose an expense-import consumer endpoint. See [Architecture §8](docs/03-ARCHITECTURE.md#8-accounting-import-mapping-and-future-shared-edition).
  - **Future shared / multi-user edition:** Requires explicit operator opt-in, book/store ownership rules, scoped receipt access, and credential/grant revocation before any background or foreground sync is added.

## Next retail improvement

The highest-value next improvement is adding **passphrase-protected encrypted backup envelopes** paired with **accounting import identifiers (`book_id`, `category_id`, `revision`)** in a versioned export:

- **Why it helps on shift:** Shop owners frequently store recovery files in shared folders or cloud drives; encrypting `.efbackup` with an authenticated cipher protects supplier and receipt details if the backup medium is exposed, while emitting stable book/category/revision fields enables idempotent month-end accounting imports without duplicate postings.
- **How benefit is demonstrated:** Wrong passphrases and 1-byte tamper mutations must fail decryption without altering the destination book, intact encrypted archives must restore identical IDs, revisions, minor units, and receipt digests, and re-importing the same accounting period twice must produce zero duplicate rows.

## Build, run, and verify

Verified on Windows 11 with Flutter 3.50.1, Dart 3.14.0, JDK 17.0.19, and Android SDK 36/37 against the isolated `ExpenseFlow_EFA_API35` emulator (`airplane_mode_on = 1`, Wi-Fi disabled).

```powershell
# 1. Inspect toolchain and resolve locked packages offline
flutter doctor -v
flutter pub get --offline --enforce-lockfile

# 2. Run static analysis and desktop unit + widget tests
flutter analyze --no-pub
flutter test --no-pub --reporter expanded

# 3. Run Android SQLite and UI integration tests on the dedicated offline emulator
flutter test --no-pub -d <expenseflow-emulator-serial> --reporter expanded `
  integration_test/ledger_recovery_test.dart `
  integration_test/large_backup_test.dart `
  integration_test/month_end_test.dart `
  integration_test/sqlite_ledger_test.dart

# 4. Build the local IT preview APK
flutter build apk --debug --target-platform android-x64 --no-pub
```

For release `store` App Bundle builds (`flutter build appbundle --flavor store --release --target-platform android-arm64 --build-number <versionCode>`), supply the `EXPENSEFLOW_STORE_*` environment variables documented in [Release evidence](docs/RELEASE-EVIDENCE.md).

## Project layout

```text
lib/
  main.dart                       # Startup, copy load, transfer sweep, background conceal, interruption alert
  domain/
    ledger.dart                   # Repository contract, Book/Category/Expense models, LedgerPeriod, LedgerFilter
    ledger_values.dart            # Currency exponents, Money integer parsing, BusinessDate, LedgerIssue, UUID v4
    receipt.dart                  # PNG/JPEG magic byte, 8 MiB, 16 MP, frame decode, and SHA-256 checks
  data/
    schema.dart                   # SQLite v2 DDL, indexes, foreign keys, and v1 -> v2 upgrade
    sqlite_ledger.dart            # Transactional SQLite repository, keyset pagination, chunked receipt reads
    private_path.dart             # Platform private ledger path, staging dirs, Android free-space check
    device_documents.dart         # MethodChannel bridge for native picker read/write and interruption state
    ledger_backup.dart            # BackupGateway / StagedRestore orchestration
    ledger_archive_format.dart    # V2 streaming binary archive codec + trailing SHA-256
    ledger_archive_rows.dart      # Bounded 128-row batches and 256 KiB BLOB slicing
    ledger_backup_v1.dart         # V1 JSON archive reader (legacy compatibility)
    ledger_backup_validation.dart   # Strict schema, exponent, field, timestamp, and receipt validation
    ledger_csv.dart               # Streaming/selected CSV formatter with formula-injection prefixing
  ui/
    common.dart                   # Material 3 light/dark paper-ledger theme, IssueNotice, confirmAction
    copy.dart                     # Typed en-US copy catalog decoder and placeholder parity check
    setup_page.dart               # Initial book creation and recovery entry point
    ledger_controller.dart        # ChangeNotifier pagination, retry cursor retention, selection state
    ledger_page.dart              # Main ledger list, CSV export actions, empty-category recovery trigger
    expense_form.dart             # Add/edit expense form with draft UUID retention and error focus
    expense_detail.dart           # Committed expense view, receipt preview/relink/remove, edit/delete
    categories_page.dart          # Category create/rename/archive/reactivate and resume-recording flow
    monthly_review.dart           # YYYY-MM and merchant filter review split by currency
    ledger_export.dart            # CSV consent preview and out-of-scope summary
    recovery_page.dart            # Backup export disclosure, staged restore preview, progress cancel
public/
  expenseflow.model.json          # Bundled authored UI copy (en-US)
android/                          # Kotlin MainActivity document chooser, backup rules, it/store flavors
ios/                              # Swift AppDelegate private directory backup exclusion and UIDocumentPicker
test/                             # Desktop unit and widget suites
integration_test/                 # On-device SQLite migration, large backup, month-end, and recovery suites
```

## Documentation and current limits

- [Architecture and data contracts](docs/03-ARCHITECTURE.md) — routes, dialogs, full use-case matrix, Mermaid diagrams, chooser/SQLite boundary, accounting mapping, and one-field extension tutorial.
- [Release evidence](docs/RELEASE-EVIDENCE.md) — exact command outputs, environment details, coverage, artifact hashes, and pending release gates.
- [Progress and handoff](docs/10-PROGRESS-AND-HANDOFF.md) and [Approved V3 specification](docs/handoff/05_FLUTTER_EXPENSEFLOW.md).
- [Flutter vertical-slice walkthrough](docs/learning/05-VERTICAL-SLICE-WALKTHROUGH.md).

**Current limits:** Android verification used local synthetic data on emulator profiles; physical ARM64 hardware checks, TalkBack spoken-order review, iOS Xcode builds/simulators (unavailable on Windows), and Play Console internal/closed testing remain open release gates. Third-party Dart packages in `pubspec.yaml` (`crypto` 3.0.8, `material_ui` 1.11.1, `sqflite` 2.4.6, `flutter_lints` 6.0.0) are resolved offline from `pubspec.lock`.
