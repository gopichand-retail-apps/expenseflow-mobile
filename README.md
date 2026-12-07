# ExpenseFlow

ExpenseFlow is a private, offline Flutter expense book for a single shop owner or assigned device operator. It keeps one private SQLite ledger per device (`book.singleton = 1`), storing every purchase in exact integer minor units alongside its business date, category, revision, and optional JPEG or PNG receipt image so month-end totals are defensible and backed by proof.

The app runs completely offline from first launch with no server, account, sign-in, or network permission. All data stays on the device unless the operator explicitly exports a CSV report or recovery backup through the host OS document chooser.

## Screens from the running app

| Purchase with attached receipt | Monthly breakdown split by currency | Restore preview on fresh install |
| --- | --- | --- |
| ![Expense detail screen showing USD 10.34 for Corner Paper Supply on 2026-11-10 under Supplies with a paper receipt image preview and Replace receipt image, Remove receipt, and Delete expense actions](docs/images/expense-receipt.png) | ![Monthly review screen for 2026-11 showing USD 10.34 under Supplies and JPY 900 under Transit in separate currency cards with drill-down links](docs/images/monthly-review.png) | ![Restore preview dialog showing Main Street Shop, Book currency USD, 2 expenses, 2 categories, 1 receipts, JPY 900, USD 10.34, Cancel, and Restore book](docs/images/restore-preview.png) |
| *Detail view confirms the corrected amount (`USD 10.34`), category, and stored receipt image.* | *Totals never mix currencies; each currency and category drills down to its exact rows.* | *Backup validation reads all frames and digests before previewing counts and totals.* |

<details>
<summary>Ledger list view after recording mixed-currency purchases</summary>

![Ledger list screen for Main Street Shop showing Metro Rail Pass JPY 900 and Corner Paper Supply USD 10.34 with export selection checkboxes and Record expense button](docs/images/ledger-home.png)

</details>

## Core bookkeeping guarantees

A retail owner or operator recording store purchases during a day's work needs two guarantees at month end:

1. **Exact currency-separated totals** stored as integer minor units in local SQLite so floating-point rounding and cross-currency mixing (`USD`, `EUR`, and `JPY`) never happen.
2. **Traceable receipts and corrections** so editing an expense or changing its receipt keeps the stable expense UUID, increments its monotonic `revision`, preserves archived historical category names, and stores the supporting JPEG or PNG image inside the book.

## Workflow: from purchase to month-end export

1. **Create or restore a book (airplane mode works).** Launch ExpenseFlow on a screen-locked, private device profile. Enter a book name (for example `Main Street Shop`), choose a default book currency (`USD`, `EUR`, or `JPY`), and enter a first category (`Supplies`), then tap **Create book**. The app opens an empty ledger (`Your book is empty`) with **Record expense**. To recover an existing book on a fresh installation instead, tap **Backup and restore**.
2. **Record a purchase and attach its receipt.** Tap **Record expense**, enter the amount using a decimal point for `USD`/`EUR` (`12.34`) or whole units for `JPY` (`900`), confirm currency, `YYYY-MM-DD` business date, category, merchant, and optional note, and tap **Save on this device**. Invalid inputs keep entered text and focus the first invalid field; duplicate taps reuse the form's single UUID so retries stay idempotent. On commit, **Expense** opens showing **Saved on this device**, committed details, and **Attach receipt image** to pick a JPEG or PNG (up to 8 MiB and 16 megapixels) through the system document picker.
3. **Correct entries or manage categories.** From **Expense**, tap **Edit expense**, update fields, tap **Save on this device**, and confirm **Save correction** (incrementing `revision` in place; stale revisions fail closed). Open **Categories** from the top bar to add, rename, archive, or reactivate categories; historical expenses keep archived category labels while new-entry pickers show active categories only. If every active category is archived, the ledger guides straight to **Categories** and offers **Continue to record expense** once an active category exists.
4. **Review month-end totals and export CSV.** Tap **Monthly review** in the top bar, enter `YYYY-MM` (invalid months report `Enter a valid month as YYYY-MM.`) and an optional merchant substring (case-insensitive ASCII literal match), and tap **Apply filters**.
   - **Filtered period export (`expenseflow-YYYY-MM-CUR.csv`):** Open a currency card (**View all `USD` expenses**) or a category row to return to **Expenses** filtered by both month and currency (plus any active category and merchant substring), then tap **Export filtered month and currency**. ExpenseFlow streams all matching rows across 50-row pages inside one SQLite transaction (`business_date DESC, id DESC`). (Tapping **View expenses for this month** shows all currencies together without enabling the single-currency filtered export button.)
   - **Selected-row export (`expenseflow-selection.csv`):** Check specific rows across the ledger (selections persist across filter changes and track each row's `(id, revision)`), then tap **Export selected (N)**. ExpenseFlow verifies every selected revision in one SQLite transaction (`readSelection`), orders the rows by `business_date DESC, id DESC`, and—when a month filter is active—warns in the preview how many selected rows fall outside the visible filter (`Selected expenses outside the visible filter: N` with per-currency counts).
   - **Confirmation preview:** Both CSV exports open a preview showing any active filter summary, row count, date span (`firstDate – lastDate`), per-currency formatted totals, out-of-filter selection counts where applicable, and the notice that receipt images are excluded and anyone with the file can read it. If zero rows match (`count == 0`), ExpenseFlow reports `No expenses match this filter.` without opening the system file chooser.
5. **Confirmed outcomes, cancellation, interruption, and errors.**
   - **Saved:** Tapping **Choose destination** and completing the native save picker shows a **`CSV saved`** snackbar on **Expenses** or **`Backup saved`** status on **Backup and restore**.
   - **Canceled:** Tapping **Cancel** in the confirmation dialog or backing out of the system chooser reports **`Transfer canceled.`**, deletes temporary staging files (`expenseflow-transfer/transfer-*`), and writes nothing.
   - **Interrupted:** If Android destroys the activity while the OS picker is open, relaunching shows **`File transfer interrupted`** and sweeps abandoned temporary files.
   - **Storage or validation failure:** Stale selections, corrupt backups, or disk-full errors (`ENOSPC` / `SQLITE_FULL`) display an accessible error notice, clean up staging files, and leave committed SQLite records and unsaved form fields intact.

## Services, storage, and configuration

| Area | Runtime detail |
| --- | --- |
| **Client** | Native Flutter app targeting Android (min API 24, target API 36) and iOS. Release Android manifests declare no `INTERNET`, camera, or broad storage permissions. |
| **Required services** | **None.** Local SQLite owns all reads and writes; the host OS provides only the system document chooser (`ACTION_OPEN_DOCUMENT`/`ACTION_CREATE_DOCUMENT` on Android; `UIDocumentPickerViewController` on iOS). |
| **Operator & ownership** | One private expense book per device (`book.singleton = 1`), operated by a single shop owner or assigned operator on a screen-locked device profile. |
| **Where data lives** | Private SQLite database `expenseflow.sqlite` (Android app databases directory; iOS `Application Support/ExpenseFlowLedger/` with `isExcludedFromBackup = true`) and transient transfer staging (`expenseflow-transfer/transfer-*`). Android `allowBackup="false"`, `backup_rules.xml`, and `data_extraction_rules.xml` exclude app data from OS cloud backup and device transfer. |
| **Configuration** | `public/expenseflow.model.json` supplies all authored `en-US` UI copy and validation messages (validated at startup by `LedgerCopy.decode`). Android `android/app/build.gradle.kts` defines the default `it` local-testing flavor (`com.gopichandretailapps.expenseflow.it`) and release-only `store` flavor configured via `EXPENSEFLOW_STORE_APPLICATION_ID`, `EXPENSEFLOW_STORE_LAST_VERSION_CODE`, `EXPENSEFLOW_STORE_KEYSTORE`, `EXPENSEFLOW_STORE_KEY_ALIAS`, `EXPENSEFLOW_STORE_KEYSTORE_PASSWORD`, `EXPENSEFLOW_STORE_KEY_PASSWORD`, and `EXPENSEFLOW_STORE_CERT_SHA256`. |
| **Startup order & health** | Loads `public/expenseflow.model.json` -> sweeps abandoned `expenseflow-transfer/transfer-*` directories -> opens `expenseflow.sqlite` with `PRAGMA foreign_keys = ON` and `PRAGMA secure_delete = ON` (applying schema v2 or upgrading v1 -> v2) -> consumes interrupted Android transfer state -> renders `SetupPage` or `LedgerPage`. If opening fails, the startup screen preserves on-device files and offers **Retry**. |

## Files leaving the device, confidentiality, and recovery

| Export type | Contents and exclusions | Who can read it and integrity |
| --- | --- | --- |
| **CSV export** (`expenseflow-selection.csv` or `expenseflow-YYYY-MM-CUR.csv`) | 8 columns with CRLF (`\r\n`) endings: `id,business_date,merchant,category,currency,amount,minor_units,note`. Quotes text fields (`"` -> `""`), leaves `amount` and `minor_units` unquoted, and prefixes formula-like text (`=`, `+`, `-`, `@`, full-width variants, leading tab/CR/LF) with `'`. Excludes `book_id`, `category_id`, `revision`, and all receipt bytes/digests. | **Plaintext UTF-8 CSV.** Anyone with access to the user-chosen file or folder can read it. |
| **Recovery backup** (`expenseflow-YYYY-MM-DD.efbackup`, V2 format) | Binary-framed stream (`ExpenseFlow Backup 2\n`) holding the book, all categories (active and archived), all expenses (IDs, category IDs, dates, currency, minor units, merchant, note, revisions, timestamps), and **raw JPEG/PNG receipt image bytes**, ending with a 32-byte SHA-256 checksum. | **Readable, unencrypted file including receipt bytes.** ExpenseFlow has no password or encryption secret; the SHA-256 digest detects accidental damage or truncation, not unauthorized access. Export backups only to a user-chosen destination you control. |

### What an accountant can reconcile today vs. future importer requirements

- **Reconcilable today from the 8-column CSV:** Using `id,business_date,merchant,category,currency,amount,minor_units,note`, an accountant can trace each line item by stable expense UUID (`id`) and timezone-independent `business_date` (`YYYY-MM-DD`), sum exact integer `minor_units` per `currency` (`USD`, `EUR`, and `JPY` kept strictly separate) and `category` display name (including archived historical categories), and tie those sums back to the CSV confirmation totals and **Monthly review** currency/category totals without floating-point drift. Because CSV omits receipt images and hashes, receipt proof must be verified inside ExpenseFlow or from a `.efbackup` archive.
- **Identifiers a future accounting importer needs:** Automated, idempotent ingestion into an external accounting ledger requires `book_id` (`book.id` UUID to namespace books/devices), `expense_id` (`id` UUID, already emitted), `business_date`, `category` plus immutable `category_id` (`expense.category_id` UUID so category renames/archives remain stable), `currency`, `minor_units`, and monotonic `revision` (`expense.revision >= 1` so edited purchases upsert cleanly and stale exports never overwrite newer state). Today's 8-column CSV omits `book_id`, `category_id`, and `revision`. See [Architecture §9](docs/03-ARCHITECTURE.md#9-accounting-import-mapping-and-future-shared-edition).

**Recovering from a lost or wiped device:** Clearing app data or uninstalling ExpenseFlow erases `expenseflow.sqlite`. To recover on a fresh installation:

1. Keep an off-device copy of your latest `.efbackup` file in a private location you control (entries created after that backup must be re-entered).
2. On the new installation's setup screen, tap **Backup and restore** -> **Choose backup to restore** and select the `.efbackup` file (supports V2 archives and legacy V1 JSON backups).
3. ExpenseFlow validates every frame, digest, schema rule, foreign key, and receipt image inside isolated temporary storage before showing **Restore preview**.
4. Confirm the book name, currency, record counts, and currency totals match, then tap **Restore book**. Existing configured books can inspect **Restore preview**, while **Restore book** remains blocked so two books never silently merge.

## Integrations and future work

- **Available today (this edition):**
  - Local-only private SQLite ledger (one book per device, zero network permissions, no account or sign-in).
  - User-initiated CSV reporting export (`expenseflow-YYYY-MM-CUR.csv` / `expenseflow-selection.csv`) and user-initiated V2 backup / V1+V2 restore through the native OS document chooser. Nothing is transmitted automatically or in the background.
- **Future work (not implemented in this edition):**
  - **Optional accounting integration:** Adding an accounting-import export profile containing `book_id`, `category_id`, and `revision` alongside `expense_id`, `business_date`, `category`, `currency`, and `minor_units` for an idempotent external accounting consumer (no external accounting importer endpoint exists today). See [Architecture §9](docs/03-ARCHITECTURE.md#9-accounting-import-mapping-and-future-shared-edition) and [Privacy boundaries §8](docs/03-ARCHITECTURE.md#8-privacy-native-storage-trust-boundaries-and-egress).
  - **Encrypted backups:** Wrapping `.efbackup` archives in a passphrase-protected, authenticated encryption envelope so supplier and receipt bytes stay protected in shared folders or cloud drives, failing closed on wrong passphrases or 1-byte tamper mutations without touching the destination book.
  - **Optional shared / multi-user sync:** Adding optional multi-device or team sync requires explicit operator opt-in, server-enforced book/store ownership rules, scoped receipt access, and credential/grant revocation before any background or foreground sync is introduced.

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

# 4. Build the local debug APK (it flavor)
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
