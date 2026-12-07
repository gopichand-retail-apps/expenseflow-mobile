# ExpenseFlow Architecture

## Contents

1. [Scope, Boundaries, and Platform Support Matrix](#1-scope-boundaries-and-platform-support-matrix)
2. [System Overview, Decisions, and Component Ownership](#2-system-overview-decisions-and-component-ownership)
3. [Routes, Dialogs, Gating, and Entry Points](#3-routes-dialogs-gating-and-entry-points)
4. [Domain Invariants, Keys, Units, Revisions, and Chooser vs. SQLite Split](#4-domain-invariants-keys-units-revisions-and-chooser-vs-sqlite-split)
5. [Use Case Matrix and Failure/Recovery Semantics](#5-use-case-matrix-and-failurerecovery-semantics)
6. [Main Write and Recovery/Read Sequence Diagrams](#6-main-write-and-recoveryread-sequence-diagrams)
7. [Guided Code Walkthrough and Independent Observation](#7-guided-code-walkthrough-and-independent-observation)
8. [Privacy, Native Storage, Trust Boundaries, and Egress](#8-privacy-native-storage-trust-boundaries-and-egress)
9. [Accounting Import Mapping and Future Shared Edition](#9-accounting-import-mapping-and-future-shared-edition)
10. [Extension Exercise: Adding One Field End-to-End](#10-extension-exercise-adding-one-field-end-to-end)
11. [Design, Accessibility, Build/Release, Traceability, Limits, and Dated Checks](#11-design-accessibility-buildrelease-traceability-limits-and-dated-checks)

---

## 1. Scope, Boundaries, and Platform Support Matrix

ExpenseFlow is a single-operator, offline-first Flutter mobile ledger. The device owns one private SQLite book (`expenseflow.sqlite`), optional JPEG/PNG receipt BLOBs, and user-initiated CSV/backup exports through the host OS document chooser. There is no authentication server, remote database, telemetry SDK, or background network synchronization in this edition.

| Dimension | Supported scope in this checkout | Verification status |
| --- | --- | --- |
| **Actor & tenancy** | One operator on an owner-controlled, screen-locked phone or tablet (`book.singleton = 1`). | Implemented and tested on Android emulator and desktop widgets. |
| **Android** | Min API 24, target API 36; ARM64 store AAB + x86-64 local QA; portrait & landscape; 200% font scale; airplane mode; `it` and `store` Gradle flavors. | Tested on API 35 (`ExpenseFlow_EFA_API35`) and API 36 16 KB emulator (`ExpenseFlow_V7_API36_16K` prior rehearsal). Physical ARM64 device pending. |
| **iOS** | Source support for `Application Support/ExpenseFlowLedger/` with `isExcludedFromBackup = true` and `UIDocumentPickerViewController` in [AppDelegate.swift](../ios/Runner/AppDelegate.swift). | Source-reviewed on Windows; macOS Xcode build, simulator, and iPhone checks pending. |
| **Offline & connectivity** | 100% functional in airplane mode from first launch; release Android bundle requests zero network permissions (`INTERNET` absent). | Manifest-verified and runtime-verified in airplane mode with Wi-Fi disabled. |
| **Cost** | \$0 incremental spend; zero hosted services required for app operation. | Verified; optional static privacy/support pages require separate owner hosting. |

---

## 2. System Overview, Decisions, and Component Ownership

```mermaid
flowchart LR
  UI["Flutter M3 UI<br/>(Setup, Ledger, Form, Detail, Review, Categories, Recovery)"] --> Copy["CopyScope / LedgerCopy<br/>(public/expenseflow.model.json)"]
  UI --> VM["LedgerController<br/>(ChangeNotifier, keyset cursor, selection)"]
  UI --> Backup["LedgerBackup / StagedRestore"]
  UI --> Csv["prepareLedgerCsv / selectedExpensesCsv"]
  VM --> Repo["LedgerRepository contract"]
  Repo --> Sqlite["SqliteLedger<br/>(app-private expenseflow.sqlite)"]
  Backup --> Codec["V2 Binary Codec &amp; V1 Reader<br/>(SHA-256 + validateBackupRow)"]
  Backup --> Staging["Isolated Staging DB<br/>(expenseflow-transfer/transfer-*)"]
  Backup --> Sqlite
  UI --> Docs["DeviceDocuments<br/>(MethodChannel expenseflow/documents)"]
  Docs --> Native["Android MainActivity / iOS AppDelegate<br/>(OS Document Chooser)"]
```

### Architecture Decisions (ADRs)

1. **ADR-01 · App-private SQLite with integer minor units (`SqliteLedger`):** Store amounts as validated 64-bit SQLite integers (`1..99,999,999,999`) with explicit ISO currency codes (`USD`, `EUR`, `JPY`) and ISO `YYYY-MM-DD` business dates so timezone shifts and floating-point rounding cannot alter month-end totals. *Alternative rejected:* storing decimal floats or client-side sums in `SharedPreferences`. *Exit/migration:* V2 binary archive exports exact table columns cleanly for fresh-device migration or future server onboarding.
2. **ADR-02 · V2 framed binary backup with staging DB (`ledger_archive_format.dart` + `LedgerBackup`):** Stream V2 archives (`ExpenseFlow Backup 2\n`) in 128-row batches and 256 KiB receipt chunks with a trailing 32-byte SHA-256 digest, removing V1's 32 MiB and 50,000-row ceiling while keeping V1 read compatibility (`ledger_backup_v1.dart`). Validate every row in a temporary private SQLite database before showing `Restore preview` or touching the target book.
3. **ADR-03 · `ChangeNotifier` + explicit `LedgerRepository` over external DI/BLoC:** Keep state transitions (`LedgerController`) and optimistic-revision persistence (`SqliteLedger`) transparent and directly testable.
4. **ADR-04 · Separate Android `it` and `store` flavors:** Retain `com.gopichandretailapps.expenseflow.it` for isolated QA and gate `store` release packaging (`validateStoreRelease`) on explicit `EXPENSEFLOW_STORE_*` process environment variables and non-debug upload signing.

### Module and Source Ownership

| Owner | Source path | Responsibility |
| --- | --- | --- |
| **App Shell** | [main.dart](../lib/main.dart) | Loads `public/expenseflow.model.json`, sweeps abandoned `transfer-*` dirs, opens `SqliteLedger`, checks interrupted Android transfers, conceals UI when inactive/paused. |
| **Domain Values** | [ledger_values.dart](../lib/domain/ledger_values.dart) | `Currency` exponents (`USD=2`, `EUR=2`, `JPY=0`), `Money` parsing, `BusinessDate`, `LedgerIssue` errors, text bounds, UUID v4 `newRecordId()`. |
| **Domain Contract** | [ledger.dart](../lib/domain/ledger.dart) | `BookSetup`, `Book`, `Category`, `ExpenseDraft`, `Expense`, `LedgerPeriod` (`YYYY-MM`), `LedgerFilter` (ASCII case-folding literal match), `LedgerRepository`. |
| **Receipt Validation** | [receipt.dart](../lib/domain/receipt.dart) | `ReceiptImage.validate`: 8 MiB byte cap, PNG/JPEG magic bytes, non-zero & 16 MP pixel bounds (overflow-guarded), reduced-frame decode, SHA-256 hex digest. |
| **SQLite Schema** | [schema.dart](../lib/data/schema.dart) | Schema version 2 DDL (`book`, `category`, `expense`, `receipt`), composite FK `(book_id, category_id)`, check constraints, indexes, v1 -> v2 upgrade. |
| **SQLite Repository** | [sqlite_ledger.dart](../lib/data/sqlite_ledger.dart) | All transactional reads/writes, keyset pagination (`50` rows), idempotent `saveExpense`, revision CAS (`_requireCurrent`), 256 KiB chunked BLOB reads. *(558 lines; kept in one file so transaction boundaries, schema column mapping, and CAS checks share one private owner.)* |
| **Private Storage** | [private_path.dart](../lib/data/private_path.dart) | Resolves platform private DB directory, creates/sweeps `expenseflow-transfer/transfer-*`, checks Android restore space (`payload + max(8 MiB, payload/4)`). |
| **OS Document Bridge** | [device_documents.dart](../lib/data/device_documents.dart), [MainActivity.kt](../android/app/src/main/kotlin/com/gopichandretailapps/expenseflow/MainActivity.kt), [AppDelegate.swift](../ios/Runner/AppDelegate.swift) | Invokes OS picker (`ACTION_OPEN_DOCUMENT`/`ACTION_CREATE_DOCUMENT`, `UIDocumentPickerViewController`), streams bytes in 64 KiB chunks, tracks Android activity interruption. |
| **Backup & Restore** | [ledger_backup.dart](../lib/data/ledger_backup.dart), [ledger_archive_format.dart](../lib/data/ledger_archive_format.dart), [ledger_archive_rows.dart](../lib/data/ledger_archive_rows.dart), [ledger_backup_v1.dart](../lib/data/ledger_backup_v1.dart), [ledger_backup_validation.dart](../lib/data/ledger_backup_validation.dart) | Coordinates V2/V1 streaming decode, strict schema/exponent/field/timestamp/receipt checks, temporary SQLite validation, preview summary, and all-or-nothing import. |
| **CSV Reporting** | [ledger_csv.dart](../lib/data/ledger_csv.dart), [ledger_export.dart](../lib/ui/ledger_export.dart) | Streams filtered or selected rows to private CSV, tracks `LedgerCsvPreview` totals & out-of-scope counts, quotes and neutralizes formula prefixes (`=`, `+`, `-`, `@`, full-width, tab/CR/LF). |
| **UI & Copy** | [copy.dart](../lib/ui/copy.dart), [common.dart](../lib/ui/common.dart), [setup_page.dart](../lib/ui/setup_page.dart), [ledger_controller.dart](../lib/ui/ledger_controller.dart), [ledger_page.dart](../lib/ui/ledger_page.dart), [expense_form.dart](../lib/ui/expense_form.dart), [expense_detail.dart](../lib/ui/expense_detail.dart), [categories_page.dart](../lib/ui/categories_page.dart), [monthly_review.dart](../lib/ui/monthly_review.dart), [recovery_page.dart](../lib/ui/recovery_page.dart) | Paper-ledger Material 3 theme, 640dp `ReadingWidth`, bundled `en-US` copy catalog validation, keyboard-safe forms, validation focus, dialogs, and progress/cancel controls. |

---

## 3. Routes, Dialogs, Gating, and Entry Points

ExpenseFlow uses `Navigator` stack routes (`MaterialPageRoute` with typed return values) and modal `AlertDialog`s; it has **no tab bar** and **no multi-role authorization** (single-device operator model; role-only actions are N/A). State-gated controls and alternate entry points are enumerated directly from source below.

### Routes (Push Stack)

| Route / Widget | Opened from | Arguments / State | Return result on pop |
| --- | --- | --- | --- |
| **Startup Gate** (`_ExpenseFlowState` in `main.dart`) | App launcher | `FutureBuilder(_opening)` | Renders loading spinner, retry error screen, `SetupPage`, or `LedgerPage`. |
| **`SetupPage`** ([setup_page.dart](../lib/ui/setup_page.dart)) | Root when `controller.setup == null` | `controller`, `onRecovery` | Automatically replaced by `LedgerPage` once `createBook` or restore sets `controller.setup`. |
| **`LedgerPage`** ([ledger_page.dart](../lib/ui/ledger_page.dart)) | Root when `controller.setup != null` | `controller`, `ledgerPath`, `onRecovery` | Root home screen. |
| **`ExpenseFormPage`** ([expense_form.dart](../lib/ui/expense_form.dart)) | `LedgerPage` (**Record expense**), `CategoriesPage` (**Continue to record expense**), or `ExpenseDetail` (**Edit expense**) | `setup`, `save` callback, optional `previous` (`Expense?`) | Pops `Expense` on commit; `null` on back/discard. |
| **`ExpenseDetail`** ([expense_detail.dart](../lib/ui/expense_detail.dart)) | `LedgerPage` (tapping any row card, or automatically after new-expense save with `saved: true`) | `expense`, `controller`, `saved`, `ledgerPath` | Pops `true` when deleted (triggers `Expense deleted` snackbar on `LedgerPage`); updates `controller` in place on edit/receipt change. |
| **`CategoriesPage`** ([categories_page.dart](../lib/ui/categories_page.dart)) | `LedgerPage` AppBar **Categories** icon, or **Add or reactivate a category** button when `setup.categories.isEmpty` (`resumeRecording: true`) | `controller`, `resumeRecording` | Pops `true` only when tapped **Continue to record expense** (`LedgerPage` immediately pushes `ExpenseFormPage`). |
| **`MonthlyReviewPage`** ([monthly_review.dart](../lib/ui/monthly_review.dart)) | `LedgerPage` AppBar **Monthly review** icon | `controller` | Pops `LedgerFilter` on tapping **View expenses for this month**, **View all &lt;CUR&gt; expenses**, or a category row. |
| **`RecoveryPage`** ([recovery_page.dart](../lib/ui/recovery_page.dart)) | `SetupPage` (**Backup and restore** text button) or `LedgerPage` AppBar **Backup and restore** icon | `backup`, `hasBook` (`controller.setup != null`) | Pops `true` after successful fresh restore (`main.dart` reloads `controller.start()` and shows `Book restored on this device`). |

### Dialogs and Native Choosers

| Dialog / Sheet | Trigger source | Actions and behavior |
| --- | --- | --- |
| **File transfer interrupted** (`AlertDialog` in `main.dart`) | Post-frame check when `_interruptedTransfer == true` after Android recreated `MainActivity` behind chooser | **OK** dismisses dialog; abandoned `transfer-*` staging was already swept in `_open()`. |
| **Save these changes?** (`confirmAction` in `expense_form.dart`) | Tapping **Save on this device** when `widget.previous != null` | **Cancel** keeps editing; **Save correction** commits `editExpense`. |
| **Discard this draft?** (`AlertDialog` in `expense_form.dart`) | System back / AppBar back when `_dirty && !_saving` (`PopScope`) | **Keep editing** stays; **Discard** pops without saving. |
| **Delete this expense?** (`confirmAction` in `expense_detail.dart`) | Tapping **Delete expense** | **Cancel** preserves expense and receipt; **Delete expense** cascades SQLite delete and pops `true`. |
| **Remove receipt?** (`confirmAction` in `expense_detail.dart`) | Tapping **Remove receipt** | **Cancel** keeps image; **Remove receipt** deletes receipt row and increments expense revision. |
| **Add / Rename category** (`_CategoryName` `AlertDialog` in `categories_page.dart`) | **Add category** button or tapping any category `ListTile` | **Cancel** discards; **Save on this device** inserts/updates category (rejects duplicates). |
| **Archive category?** (`confirmAction` in `categories_page.dart`) | Tapping archive icon on an active category (unarchiving skips confirmation) | **Cancel** keeps active; **Archive category** sets `archived = 1`. |
| **CSV export confirmation** (`_confirmExport` in `ledger_export.dart`) | **Export selected (N)** or **Export filtered month and currency** | Shows applied scope, count, date span, currency totals, outside-filter count/currencies (for manual export), and plaintext privacy notice. **Cancel** -> `Transfer canceled.`; **Choose destination** -> native save picker. |
| **Save a private backup?** (`confirmAction` in `recovery_page.dart`) | **Create recovery backup** (only shown when `hasBook == true`) | Discloses readable unencrypted format and lack of password. **Cancel** -> `Transfer canceled.`; **Choose destination** -> generates V2 file then opens native save picker. |
| **Restore preview** (`_preview` in `recovery_page.dart`) | After `LedgerBackup.stage()` passes full validation | Shows book name, `Book currency · <CUR>`, counts (`expenses · categories · receipts`), currency-separated totals. If `hasBook == true`, displays `restoreBlocked` notice and hides **Restore book**; if `hasBook == false`, offers **Cancel** and **Restore book**. |
| **OS Document Chooser** (`MainActivity.kt` / `AppDelegate.swift`) | `DeviceDocuments.pickInto` or `DeviceDocuments.save` | Opens Android `ACTION_OPEN_DOCUMENT` / `ACTION_CREATE_DOCUMENT` (`EXTRA_LOCAL_ONLY = true`) or iOS `UIDocumentPickerViewController`. |

### State-Gated Actions & Alternate Entry Points

- **Empty book (`setup == null`):** Only `SetupPage` (create book) and `RecoveryPage` (restore only; **Create recovery backup** hidden) are reachable.
- **Zero active categories (`setup.categories.isEmpty`):** `LedgerPage` shows `noActiveCategory` guidance and flips its primary CTA from **Record expense** to **Add or reactivate a category** (`_manageCategories(resumeRecording: true)`). After creating or reactivating a category, `CategoriesPage` shows **Continue to record expense**, which returns to `LedgerPage` and launches `ExpenseFormPage` directly.
- **Filtered month + currency view:** `LedgerPage` shows **Export filtered month and currency** only when both `scope.period != null` and `scope.currency != null`, plus **Show all expenses** (`clearFilter`) in the header whenever `scope.period != null`.
- **Manual export selection:** **Export selected (N)** and **Clear selected expenses** appear at the bottom of `LedgerPage` only when `controller.selectedCount > 0`, persisting across filter changes and revealing outside-filter counts in `_confirmExport`.

---

## 4. Domain Invariants, Keys, Units, Revisions, and Chooser vs. SQLite Split

### Keys, Money Units, Dates, and Revisions

| Entity / Concept | Format and Invariant | Owner |
| --- | --- | --- |
| **IDs (`book`, `category`, `expense`, `receipt`)** | UUID v4 generated by `newRecordId()` (`Random.secure()`); up to 128 chars in archive validation. `ExpenseFormPage` allocates one `_id` per route `State` so retries after storage errors reuse the same identity. | [ledger_values.dart](../lib/domain/ledger_values.dart), [expense_form.dart](../lib/ui/expense_form.dart) |
| **Singleton book** | `book.singleton = 1` (`UNIQUE CHECK (singleton = 1)`), `locale = 'en-US'`, `name` 1–80 runes, default `currency` in `USD`/`EUR`/`JPY`. | [schema.dart](../lib/data/schema.dart) |
| **Category scope** | Composite FK `FOREIGN KEY (book_id, category_id) REFERENCES category(book_id, id)` prevents cross-book links. `UNIQUE (book_id, normalized_name)` prevents case/whitespace duplicates (`normalizedCategoryName`). `archived` (`0`/`1`) hides retired categories from new entries while keeping historical expense joins valid. | [schema.dart](../lib/data/schema.dart), [sqlite_ledger.dart](../lib/data/sqlite_ledger.dart) |
| **Money minor units** | Stored as SQLite `INTEGER` (`CHECK (typeof(minor_units) = 'integer' AND minor_units BETWEEN 1 AND 99999999999)`). `Money.parse` rejects commas, signs, zero, excess decimals (`> currency.exponent`), and overflow. Aggregates group by `currency` without mixing unlike currencies. | [ledger_values.dart](../lib/domain/ledger_values.dart), [sqlite_ledger.dart](../lib/data/sqlite_ledger.dart) |
| **Business date vs. timestamps** | `business_date` is a validated Gregorian `YYYY-MM-DD` string (`BusinessDate.parse`, year >= 1), independent of device timezone changes. `created_at` and `updated_at` are UTC ISO-8601 instants (`updated_at >= created_at`). | [ledger_values.dart](../lib/domain/ledger_values.dart), [sqlite_ledger.dart](../lib/data/sqlite_ledger.dart) |
| **Revisions & CAS** | New expenses start at `revision = 1`. Every effective field edit (`editExpense`) or receipt attach/replace/remove (`changeReceipt`) checks `_requireCurrent` (`current.revision == previous.revision`), writes `revision = current.revision + 1`, and throws `LedgerIssue.staleExpense` on mismatch. Identical-payload `saveExpense` retries return the existing row idempotently; changed-payload collisions on the same UUID throw `LedgerIssue.saveConflict`. `readSelection` checks every selected `(id, revision)` pair before CSV export. | [sqlite_ledger.dart](../lib/data/sqlite_ledger.dart) |
| **Receipt constraints** | 1-to-0..1 relationship (`expense_id UNIQUE REFERENCES expense(id) ON DELETE CASCADE`). Encoded bytes `1..8,388,608` (8 MiB), PNG or JPEG magic header, dimensions `1..16,000,000` with `width * height <= 16,000,000`, reduced-frame decode verification, and stored `sha256` verified on `readReceipt`, `writeArchive`, and `validateBackupRow`. | [receipt.dart](../lib/domain/receipt.dart), [schema.dart](../lib/data/schema.dart) |

### How the Native Document Chooser and SQLite Transaction Divide Responsibility

Responsibility is strictly partitioned across a **private staging boundary** (`expenseflow-transfer/transfer-<random>/`):

1. **Native Document Chooser (`MainActivity.kt` / `AppDelegate.swift`) owns external URI access and raw byte transport:**
   - Rejects any staging path outside `<ledgerParent>/expenseflow-transfer/transfer-*` (canonical/symlink-resolved path validation on both platforms).
   - Launches OS picker (`ACTION_OPEN_DOCUMENT` / `ACTION_CREATE_DOCUMENT` or `UIDocumentPickerViewController`) so the app never requests broad storage permissions (`READ_EXTERNAL_STORAGE`/`MANAGE_EXTERNAL_STORAGE`).
   - Streams bytes in bounded **64 KiB** chunks on a background worker (`Executors.newSingleThreadExecutor()` / `DispatchQueue`), enforcing `maxBytes` during read (before full allocation) and checking Android `StatFs` free space (`count + 8 MiB` reserve) on each chunk.
   - Persists only a numeric `active_request` ID in Android `SharedPreferences` (`document_transfer`) before launching the picker. If Android destroys/recreates `MainActivity` while the chooser is open, the new `MainActivity` has `pending == null`, discards the late `onActivityResult`, and startup `consumeInterruption()` prompts the operator while `clearAbandonedTransfers` deletes leftover staging folders.
   - On Android write failures, attempts `DocumentsContract.deleteDocument` cleanup (providers may retain partial documents; V2 archive trailing SHA-256 rejects incomplete files on restore).
2. **SQLite Transactions (`SqliteLedger`) own relational invariants, staging validation, and atomic commit:**
   - Never parses or writes directly to an external OS `content://` URI or security-scoped `URL`.
   - On **backup export**, `withArchiveRows` runs inside one `_db.transaction(...)` snapshot (`ArchiveRows`), batching metadata by `128` rows and slicing receipt BLOBs via `substr(data, offset, 262144)` to stay clear of Android `CursorWindow` limits, writing to private staging before the native chooser saves the file.
   - On **restore**, `LedgerBackup.stage` verifies free space (`payload + max(8 MiB, payload/4)`), validates framing/manifest/exponents/fields/receipts into a **separate temporary SQLite database** (`staging.sqlite`) with `PRAGMA foreign_keys = ON`, deletes the raw picked file before preview, and only enters `_target.restoreRows(...)` after the operator confirms **Restore book**. `_target.restoreRows` checks `_readBook(txn) == null` and inserts `book -> category -> expense -> receipt` inside one atomic transaction; any cancellation, `SQLITE_FULL`, trigger abort, or constraint error rolls back `_target` completely while `StagedRestore.close()` deletes `staging.sqlite` and its transfer directory.

---

## 5. Use Case Matrix and Failure/Recovery Semantics

| Use case | Actor & prereqs | Screen chain | Data read / mutation & owner | Expected result & independent test |
| --- | --- | --- | --- | --- |
| **1. First launch -> create book** | Shop owner; `setup == null` | `SetupPage` -> `LedgerPage` | `SqliteLedger.createBook` inserts `book` + initial `category` in 1 txn; `LedgerController.start` updates `setup`. | Empty ledger opens with `Your book is empty` and **Record expense**. Tested in [ledger_flows_test.dart](../test/ledger_flows_test.dart), [sqlite_ledger_test.dart](../integration_test/sqlite_ledger_test.dart). |
| **2. First launch -> restore book** | Shop owner; `setup == null`, valid `.efbackup` | `SetupPage` -> `RecoveryPage` -> Picker -> Preview -> `LedgerPage` | `DeviceDocuments.pickInto` -> `LedgerBackup.stage` (staging SQLite) -> `StagedRestore.commit` (`SqliteLedger.restoreRows`). | Book, categories, expenses, revisions, dates, and receipts match source; `main.dart` reloads `controller.start()`. Tested in [ledger_recovery_test.dart](../integration_test/ledger_recovery_test.dart), [large_backup_test.dart](../integration_test/large_backup_test.dart). |
| **3. Category create / rename / archive / reactivate** | Owner; `setup != null` | `LedgerPage` -> `CategoriesPage` (`_CategoryName` dialog) | `SqliteLedger.readCategories` (usage `LEFT JOIN`), `saveCategory` (duplicate `normalized_name` check & CAS on `name, archived`). | Duplicate rejected; archived category keeps historical expenses & drops from new-entry dropdown; archiving last active category offers `recoverCategories` -> `Continue to record expense`. Tested in [month_end_test.dart](../integration_test/month_end_test.dart), [ledger_flows_test.dart](../test/ledger_flows_test.dart). |
| **4. Record expense** | Owner; >= 1 active category | `LedgerPage` -> `ExpenseFormPage` -> `ExpenseDetail` | `ExpenseFormPage` holds UUID `_id`; `SqliteLedger.saveExpense` inserts `revision = 1` or idempotently returns matching row. | Detail shows `Saved on this device`; ledger refreshes at page 1. Tested in [expense_form_test.dart](../test/expense_form_test.dart), [sqlite_ledger_test.dart](../integration_test/sqlite_ledger_test.dart). |
| **5. View & correct expense** | Owner; existing expense | `LedgerPage` -> `ExpenseDetail` -> `ExpenseFormPage` -> `Save these changes?` -> `ExpenseDetail` | `SqliteLedger.editExpense` verifies `_requireCurrent`, keeps `id` & `created_at`, increments `revision` (no-op if unchanged). | Updated amount/date/category/merchant visible immediately and after restart; `_selected[id]` updates revision. Tested in [expense_form_test.dart](../test/expense_form_test.dart), [ledger_recovery_test.dart](../integration_test/ledger_recovery_test.dart). |
| **6. Delete expense** | Owner; existing expense | `ExpenseDetail` -> `Delete this expense?` -> `LedgerPage` | `SqliteLedger.deleteExpense` checks revision; SQLite `ON DELETE CASCADE` deletes `receipt` row. | Removed from ledger and totals; `readReceipt` returns `null`; snackbar shows `Expense deleted`. Tested in [ledger_recovery_test.dart](../integration_test/ledger_recovery_test.dart). |
| **7. Attach / replace / remove receipt** | Owner; existing expense | `ExpenseDetail` -> OS Picker (or `Remove receipt?`) | `DeviceDocuments.pickInto(image: true, maxBytes: 8 MiB)` -> `ReceiptImage.validate` -> `SqliteLedger.changeReceipt` (replaces receipt & increments expense `revision`). | Image preview renders via `ResizeImage`; replacing/removing increments expense `revision`; missing/corrupt receipt offers relink/remove. Tested in [ledger_flows_test.dart](../test/ledger_flows_test.dart), [ledger_recovery_test.dart](../integration_test/ledger_recovery_test.dart). |
| **8. Monthly review, filter & pagination retry** | Owner; `setup != null` | `LedgerPage` -> `MonthlyReviewPage` -> `LedgerPage` (filtered) | `SqliteLedger.review` groups by `(currency, category)` for `YYYY-MM` + ASCII literal merchant match; `readLedger` pages 50 rows with keyset `(business_date, id)`. | Separate currency cards & category drill-downs; failed page 3 retains cursor and `retry()` appends remaining rows once without duplicates. Tested in [month_end_test.dart](../integration_test/month_end_test.dart), [ledger_pagination_test.dart](../test/ledger_pagination_test.dart), [ledger_recovery_test.dart](../integration_test/ledger_recovery_test.dart). |
| **9. Hand-picked vs. filtered CSV export** | Owner; selected rows or filtered month+currency | `LedgerPage` -> `_confirmExport` -> OS Save Picker | Hand-picked calls `readSelection(selected)` (verifying `(id, revision)` pairs) and `prepareLedgerCsv(..., visibleScope: scope)` tracks out-of-scope counts in `LedgerCsvPreview`; filtered calls `visitPeriod(scope)` across all pages in 1 txn; `prepareLedgerCsv` writes CRLF CSV with formula-prefix neutralization (`amount` and `minor_units` unquoted). | Shows `CSV saved` snackbar on save, `Transfer canceled.` on cancel, or `No expenses match this filter.` when 0 rows match. Tested in [month_end_test.dart](../integration_test/month_end_test.dart), [ledger_csv_test.dart](../test/ledger_csv_test.dart), [ledger_flows_test.dart](../test/ledger_flows_test.dart). |
| **10. Create backup & restore preview/cancel/commit** | Owner; `hasBook == true` for export, `hasBook == false` for commit | `RecoveryPage` -> Consent (`_backUp`) or Picker -> Preview -> Commit (`_restore`) | `writeArchive` streams consistent txn snapshot + SHA-256; `stage` validates V1/V2 into `staging.sqlite`; `commit` imports atomically if `book == null`. | `Backup saved` vs. `Transfer canceled.`; preview blocks occupied book; fresh restore matches all IDs, revisions, dates, categories, and receipts. Tested in [ledger_recovery_test.dart](../integration_test/ledger_recovery_test.dart), [large_backup_test.dart](../integration_test/large_backup_test.dart), [ledger_backup_codec_test.dart](../test/ledger_backup_codec_test.dart). |

### Failure, Cancellation, Empty, Denied, Interrupted, Retry, and Restart Matrix

| Condition | Exact system behavior |
| --- | --- |
| **Validation / Empty inputs** | `ExpenseFormPage` retains entered values and focuses the first invalid `TextFormField`. `MonthlyReviewPage` rejects invalid `YYYY-MM` with `Enter a valid month as YYYY-MM.`. Empty book invites first purchase; empty filtered review/ledger displays `No expenses match this filter.` or `This month has no recorded expenses.`. |
| **Picker canceled / Permission denied** | Native chooser cancellation returns `false` (`RESULT_CANCELED` or `documentPickerWasCancelled`). Drafts and existing expenses remain intact; `RecoveryPage` and `LedgerPage` report `Transfer canceled.`. No broad storage or camera permissions are requested; denied picker access maps to `LedgerIssue.fileUnavailable` without data loss. |
| **Disconnected / Airplane mode** | Normal operating state; no network call exists anywhere in the app. |
| **Interrupted transfer (Activity recreation or kill)** | Android `MainActivity` detects `pending == null && ACTIVE != 0` on relaunch, clears `ACTIVE`, discards late picker results, sweeps `expenseflow-transfer/transfer-*`, and displays `File transfer interrupted`. In-progress SQLite transactions roll back automatically. |
| **Interrupted / Truncated / Corrupt restore** | `readArchive` / `readLegacyBackup` / `validateBackupRow` / `staging.sqlite` reject truncated frames, extra trailing bytes, bad SHA-256 digests, unsupported versions, and constraint errors before `Restore preview` opens. Canceling during `checkingBackup`, `restoringBackup`, or `Restore preview`, or killing the process before commit leaves destination rows completely unchanged. |
| **Storage full (`SQLITE_FULL` / `ENOSPC` / Android reserve)** | `checkRestoreSpace` and `MainActivity` `TRANSFER_RESERVE` (8 MiB) fail closed with `LedgerIssue.storageUnavailable`. `SqliteLedger` rolls back failed writes; `ExpenseFormPage` keeps entered form text and UUID `_id` for safe retry. |
| **Retry & Restart** | `ExpenseFormPage` reuses one UUID so uncertain duplicate `saveExpense` retries are idempotent (`saveConflict` if payload changed). `LedgerController._retry` retains the exact failed `(date, id)` keyset cursor. Cold restart reloads all committed rows and sweeps abandoned staging directories. |

---

## 6. Main Write and Recovery/Read Sequence Diagrams

### Main Write Path (Record / Correct Expense + Attach Receipt)

```mermaid
sequenceDiagram
  autonumber
  actor Op as Shop Owner
  participant Form as ExpenseFormPage
  participant Detail as ExpenseDetail
  participant Ctrl as LedgerController
  participant DB as SqliteLedger (SQLite txn)
  participant Picker as Native Chooser (MainActivity / AppDelegate)

  Op->>Form: Enter amount, currency, date, category, merchant
  Form->>Form: Validate Money.parse & BusinessDate.parse (focus first error)
  alt Valid draft
    Form->>Ctrl: saveExpense(draftUuid, draft)
    Ctrl->>DB: BEGIN TXN -> check book, category archived=0, existing id
    DB-->>Ctrl: COMMIT (revision = 1) -> Expense
    Ctrl-->>Form: Expense
    Form-->>Detail: Navigate with saved=true
  end
  Op->>Detail: Tap Attach receipt image
  Detail->>Picker: DeviceDocuments.pickInto(stagingFile, maxBytes=8MiB, image=true)
  alt User picks image within bounds
    Picker-->>Detail: true (64 KiB stream copied to transfer-* staging)
    Detail->>Detail: ReceiptImage.validate (magic bytes, 16 MP, frame decode, SHA-256)
    Detail->>Ctrl: changeReceipt(expense, validatedImage)
    Ctrl->>DB: BEGIN TXN -> verify revision -> replace receipt -> revision + 1 -> COMMIT
    DB-->>Ctrl: Updated Expense (receiptId, revision = 2)
    Ctrl->>Ctrl: _reloadLoaded() -> notifyListeners()
  else Picker canceled or oversized
    Picker-->>Detail: false or FILE_TOO_LARGE
    Detail-->>Op: Preserve existing expense (no partial receipt row)
  end
```

### Recovery and Read Path (Backup Export, Staged Restore, and Interruption Handling)

```mermaid
sequenceDiagram
  autonumber
  actor Op as Shop Owner
  participant Page as RecoveryPage
  participant Backup as LedgerBackup
  participant Stage as Staging SQLite
  participant Target as Target SqliteLedger
  participant Picker as Native Chooser

  Op->>Page: Tap Create recovery backup -> Approve consent
  Page->>Backup: writeTo(stagingBackupFile)
  Backup->>Target: withArchiveRows (1 consistent SQLite txn)
  Target-->>Page: Stream 128-row batches & 256 KiB receipt chunks + trailing SHA-256
  Page->>Picker: DeviceDocuments.save(stagingBackupFile)
  alt Saved
    Picker-->>Page: true -> show "Backup saved"
  else Canceled
    Picker-->>Page: false -> show "Transfer canceled."
  end

  Op->>Page: Tap Choose backup to restore
  Page->>Picker: DeviceDocuments.pickInto(pickedFile)
  alt Activity recreated behind picker
    Picker--xPage: Late onActivityResult discarded (pending == null)
    Note over Page,Target: Next launch sweeps transfer-* &amp; shows "File transfer interrupted"
  else File copied to private staging
    Page->>Backup: stage(pickedFile)
    Backup->>Stage: Open staging.sqlite -> validate V1/V2 frames, SHA-256, FKs, receipts
    alt Corrupt, truncated, or wrong schema
      Stage-->>Page: LedgerIssue.invalidBackup / unsupportedBackup (staging deleted)
    else Valid archive
      Backup->>Page: Delete pickedFile -> return BackupPreview
      Page->>Op: Show Restore preview (book, currency, counts, totals)
      alt Destination already has book OR user cancels
        Page->>Stage: close() &amp; delete transfer-* (target untouched)
      else Fresh destination AND user taps Restore book
        Page->>Target: commit() -> BEGIN TXN -> verify book == null -> batch insert -> COMMIT
        Target-->>Page: Restored -> pop(true) -> LedgerController.start()
      end
    end
  end
```

---

## 7. Guided Code Walkthrough and Independent Observation

Follow a complete transaction across the five core modules:

1. **Draft & Validation ([expense_form.dart](../lib/ui/expense_form.dart)):** `_ExpenseFormPageState` generates one UUID v4 `_id` (`newRecordId()`) when created (`late final _id = widget.previous?.id ?? newRecordId();`). In `_save()`, `_form.currentState!.validate()` runs `Money.parse(_currency, ...)` and `BusinessDate.parse(...)`; if any field fails, `_fields.indexWhere((f) => f.currentState!.hasError)` moves focus to the first invalid `FocusNode` while keeping all entered text. Valid input calls `widget.save(_id, draft)` with `_saving = true` to block duplicate taps.
2. **Monthly Drill-Down ([monthly_review.dart](../lib/ui/monthly_review.dart)):** `_MonthlyReviewPageState` validates `LedgerPeriod(_month.text)` (`YYYY-MM`, throwing `LedgerIssue.invalidMonth` on bad input), trims `_merchant.text`, and awaits `widget.controller.review(_period, merchant: _appliedMerchant)`. The returned `List<CategoryTotal>` is grouped per `Currency` into separate cards; tapping **View expenses for this month**, **View all &lt;CUR&gt; expenses**, or a category tile pops a `LedgerFilter` back to `LedgerPage` (`controller.filter(filter)`), preserving the active merchant substring and carrying the scope into CSV export.
3. **Repository Consistency ([sqlite_ledger.dart](../lib/data/sqlite_ledger.dart)):** Every SQLite connection runs `PRAGMA foreign_keys = ON` and `PRAGMA secure_delete = ON`. `saveExpense` inspects `_findExpense(txn, book.id, id)`: an identical draft returns the committed row idempotently while a changed draft throws `LedgerIssue.saveConflict`. `editExpense`, `deleteExpense`, and `changeReceipt` call `_requireCurrent`, verifying `current.revision == previous.revision` before incrementing `revision`. `_readLedgerPage` orders by `e.business_date DESC, e.id DESC LIMIT 50` using `(e.business_date < ? OR (e.business_date = ? AND e.id < ?))`.
4. **Backup Validation ([ledger_backup_validation.dart](../lib/data/ledger_backup_validation.dart)):** Both V2 (`readArchive`) and V1 (`readLegacyBackup`) validate the manifest through `validateBackupMetadata` (schema version range and exact currency exponents `USD:2, EUR:2, JPY:0`) and pass every decoded row through `validateBackupRow`: checking trimmed text (`requiredText(value, max) == value`), NUL absence, strict normalized category names, valid `BusinessDate`, positive integer `minor_units <= maxMinorUnits`, strict UTC `DateTime.toIso8601String()` ordering (`updated_at >= created_at`), and full `ReceiptImage.validate` matching stored `mime` and `sha256`.
5. **Recovery Orchestration ([recovery_page.dart](../lib/ui/recovery_page.dart)):** `_RecoveryPageState._run` allocates a unique `transfer-*` directory and guarantees `directory.delete(recursive: true)` in `finally`. `_backUp` enforces explicit privacy consent (`backupConsentTitle`) before generating the V2 file and launching `DeviceDocuments.save`. `_restore` copies the picked archive via `DeviceDocuments.pickInto`, calls `widget.backup.stage` with cancelable progress (`_rowsProcessed`), deletes the raw copy before showing `_preview`, and commits inside `StagedRestore.commit` only when `!widget.hasBook` and the operator confirms **Restore book**.

### How to Independently Observe Committed Results

- **In Dart/Flutter tests (`integration_test/`):** Close `SqliteLedger` and reopen either a fresh `SqliteLedger.open(path)` instance or an independent `openDatabase(path, readOnly: true, singleInstance: false)` connection to inspect raw SQLite `PRAGMA user_version`, `PRAGMA integrity_check`, `PRAGMA foreign_key_check`, `typeof(minor_units)`, `revision`, and per-currency `SUM(minor_units)`.
- **On the isolated debug/rooted QA emulator:** Force-stop the app (`am force-stop <package>`), pull `databases/expenseflow.sqlite` via `adb exec-out run-as <package> cat databases/expenseflow.sqlite`, and query it in desktop `sqlite3` (`PRAGMA integrity_check; PRAGMA foreign_key_check; SELECT currency, SUM(minor_units) FROM expense GROUP BY currency;`). Compare exported `.efbackup` receipt SHA-256 digests and raw PNG/JPEG bytes against SQLite `receipt` rows, and parse exported `.csv` files directly with `csv.DictReader`.

---

## 8. Privacy, Native Storage, Trust Boundaries, and Egress

| Surface / Artifact | Trust Boundary & Control | Egress / Retention |
| --- | --- | --- |
| **`expenseflow.sqlite`** | OS app sandbox (`databases/` on Android; `Application Support/ExpenseFlowLedger/` with `FileProtectionType.completeUntilFirstUserAuthentication` & `isExcludedFromBackup = true` on iOS). Android manifest disables cloud backup and device transfer (`allowBackup="false"`, [backup_rules.xml](../android/app/src/main/res/xml/backup_rules.xml), [data_extraction_rules.xml](../android/app/src/main/res/xml/data_extraction_rules.xml)). App conceals UI behind `Ledger hidden` on lifecycle loss (`main.dart`). | Never leaves the device automatically. Deleted on uninstall or OS Clear Data. |
| **`expenseflow-transfer/transfer-*`** | Canonicalized private staging directory inside `ledgerParent`. Deleted in `finally` blocks and swept on startup by `clearAbandonedTransfers`. | Transient local staging only. |
| **Android `it` / `store` Manifest** | Release manifest ([AndroidManifest.xml](../android/app/src/main/AndroidManifest.xml)) requests **no `INTERNET`**, camera, or broad storage permissions. | Zero background network egress. |
| **User-exported CSV** | Written only after `_confirmExport` consent + user destination selection via OS document picker. Excludes receipt images/IDs; neutralizes spreadsheet formula prefixes. | Leaves app sandbox only to operator-selected destination; plaintext UTF-8 CSV retained/managed by destination owner. |
| **User-exported `.efbackup`** | Written only after `backupConsent` disclosure + user destination selection. Carries all tables plus raw JPEG/PNG receipt bytes; trailing 32-byte SHA-256 detects corruption/truncation; **not encrypted**. | Leaves app sandbox only to operator-selected destination; readable by anyone with file access, including receipt images. |

---

## 9. Accounting Import Mapping and Future Shared Edition

ExpenseFlow's current integration surface is strictly **user-initiated local export**. It never transmits a receipt or book in the background.

### What Today's 8-Column CSV Supports for Accounting Reconciliation

From today's exported CSV (`id,business_date,merchant,category,currency,amount,minor_units,note`), an accountant can reconcile every exported row by stable expense UUID (`id`) and timezone-independent `business_date` (`YYYY-MM-DD`), sum exact integer `minor_units` grouped by `currency` (`USD`, `EUR`, `JPY` separate) and `category` display name (including archived historical categories), and tie those sums directly to the export confirmation totals and **Monthly review** breakdown without floating-point drift. Because CSV excludes receipt bytes and SHA-256 digests, receipt proof must be verified inside ExpenseFlow or via a `.efbackup` archive. Automated multi-export ingestion into an external ledger, passphrase-encrypted backups, and optional shared sync remain **future work**.

### Proposed Optional Accounting Import Mapping

An optional future accounting importer ingesting ExpenseFlow records needs the following canonical field mapping:

| Accounting import field | Source in ExpenseFlow SQLite / V2 backup | Present in current 8-column CSV? | Notes for consumer contract |
| --- | --- | --- | --- |
| `book_id` | `book.id` (UUID) | **Missing** | Required to namespace multi-device or multi-book imports. |
| `expense_id` | `expense.id` (UUID) | Yes (`id`) | Stable idempotency key per purchase across edits and exports. |
| `business_date` | `expense.business_date` (`YYYY-MM-DD`) | Yes (`business_date`) | Posting date in book calendar, independent of time zone. |
| `category` / `category_id` | `category.name` + `expense.category_id` (UUID) | Partial (`category` name only; **`category_id` missing**) | Consumer should key by `(book_id, category_id)` so renames/archiving do not break mappings. |
| `currency` | `expense.currency` (`USD`, `EUR`, `JPY`) | Yes (`currency`) | Consumer must store/aggregate per ISO currency without implicit FX conversion. |
| `minor_units` | `expense.minor_units` (`INTEGER > 0`) | Yes (`minor_units`) | Exact integer minor units matching declared currency exponent (`2` or `0`). |
| `revision` | `expense.revision` (`INTEGER >= 1`) | **Missing** | Required so re-exported corrections (`12.34` -> `10.34`, rev 2 -> rev 3) upsert cleanly and stale exports never overwrite newer state. |

### Missing Producer Columns and Consumer Work (Observed Read-Only)

- **Missing CSV columns:** `lib/data/ledger_csv.dart` currently emits 8 reporting columns (`id,business_date,merchant,category,currency,amount,minor_units,note`). Adding an accounting-import export mode (or versioned JSON/CSV profile) requires adding `book_id`, `category_id`, and `revision` (plus deciding whether `receipt_sha256` / `updated_at` are included).
- **Missing consumer service work:** Read-only inspection of sibling retail contracts in the workspace confirms no accounting expense-import endpoint exists today:
  - `FinCore` (`FinCore/fincore-backend/src/main/resources/db/migration/V1__fincore_schema.sql`) models USD-only `bank_accounts`, `transfers`, and `ledger_entries` with fixed banking categories (`INCOME`, `HOUSING`, `GROCERIES`, `TRANSPORT`, `UTILITIES`, `DINING`, `TRANSFER`, `OTHER`), not multi-currency retail expense books.
  - `RetailPulse` models store sales/reporting projections rather than expense payables.
  - **Acceptance criterion before enabling any accounting import:** An owner-approved accounting API/importer must accept `(book_id, expense_id, revision, business_date, category_id, category, currency, minor_units)` idempotently, ignore stale revisions (`incoming.revision <= stored.revision`), keep currencies separate, and reconcile batch totals before commit.

### Prerequisites for a Future Shared Edition

Before introducing any multi-user or cloud sync in a future edition, the owner must approve and implement:

1. **Explicit opt-in:** Single-device private mode stays offline-first; sync requires explicit operator enrollment.
2. **Ownership & tenancy model:** Verified book/location membership enforced server-side (never trusting client IDs).
3. **Receipt access boundary:** Scoped authorization and private object storage for receipt attachments (distinct from summary ledger rows).
4. **Revocation & device offboarding:** Expiring credentials, server-side revocation checks on reads/writes/receipt downloads, and clean local cache purge on revocation or sign-out.

---

## 10. Extension Exercise: Adding One Field End-to-End

**Goal:** Add an optional `purpose` text field (`maxLength = 120`, trimmed, empty -> `null`, no NUL characters) across domain, SQLite schema upgrade, UI, CSV export, and V1/V2 backup compatibility while keeping existing schema-1/2 data readable.

| Layer | File(s) to update | Exact change |
| --- | --- | --- |
| **1. Domain** | [ledger_values.dart](../lib/domain/ledger_values.dart), [ledger.dart](../lib/domain/ledger.dart) | Add `maxPurposeLength = 120` and `optionalPurpose(String raw)` returning `String?` (throwing `LedgerIssue.textTooLong` if `> 120` or contains `\u0000`). Add `final String? purpose;` to `ExpenseDraft`. |
| **2. Schema & Migration** | [schema.dart](../lib/data/schema.dart) | Bump `ledgerSchemaVersion` from `2` to `3`. Add `'purpose'` to `ledgerTables['expense']`. In `createLedgerSchema`, add `purpose TEXT CHECK (purpose IS NULL OR length(purpose) <= 120)`. In `upgradeLedgerSchema`, add `if (oldVersion < 3 && newVersion >= 3) { await db.execute('ALTER TABLE expense ADD COLUMN purpose TEXT CHECK (purpose IS NULL OR length(purpose) <= 120)'); }`. |
| **3. Repository** | [sqlite_ledger.dart](../lib/data/sqlite_ledger.dart) | Map `'purpose': draft.purpose` in `_draftColumns`, read `row['purpose'] as String? ?? ''` in `_expense`, and compare `a.purpose == b.purpose` in `_sameDraft` (so duplicate-command idempotency detects payload differences!). |
| **4. UI & Copy** | [public/expenseflow.model.json](../public/expenseflow.model.json), [copy.dart](../lib/ui/copy.dart), [expense_form.dart](../lib/ui/expense_form.dart), [expense_detail.dart](../lib/ui/expense_detail.dart) | Add `"purpose": "Purpose (optional)"` to `expenseflow.model.json` and `Copy.purpose`. Add a `TextFormField` controller/focus node/disposal in `ExpenseFormPage` (`_markDirty`), and display `purpose` on `ExpenseDetail`. |
| **5. CSV Export** | [ledger_csv.dart](../lib/data/ledger_csv.dart) | Append `purpose` column to `_header` and `_cell(draft.purpose ?? '')` to `_row` (keeps formula-injection neutralization). Update `Copy.csvConsent` and `month_end_test.dart` header assertions. |
| **6. Backup Compatibility** | [ledger_archive_format.dart](../lib/data/ledger_archive_format.dart), [ledger_backup_v1.dart](../lib/data/ledger_backup_v1.dart), [ledger_backup_validation.dart](../lib/data/ledger_backup_validation.dart) | Update `validateBackupMetadata` to allow schemas `1..3`. When restoring an older schema 1 or 2 archive into schema 3 staging, supply default `'purpose': null` for `expense` rows before `validateBackupRow` and `insertArchiveRows`. Validate `if (row['purpose'] != null) _text(row['purpose'], maxPurposeLength)` in `_expense`. |

**Concrete verification check:** Populate a version-2 SQLite database with one existing expense (no `purpose` column), close it, reopen with schema-3 `SqliteLedger.open(path)`, verify the existing row opens with `purpose == null` and unchanged `id`, `minor_units`, and `revision`; insert a second expense with `purpose = 'Store restock'`; export V2 backup and restore a schema-2 backup fixture into a fresh schema-3 DB; reopen read-only SQLite and verify both rows, CSV output (`"'=..."` formula safety on `purpose`), and restored values survive restart.

---

## 11. Design, Accessibility, Build/Release, Traceability, Limits, and Dated Checks

- **Design & Accessibility:** Material 3 paper-ledger palette (`#FAF8F2` / `#16231E` surface, `#182822` / `#E9F2EA` ink, `#145747` / `#91D6B8` primary, tabular numerals `FontFeature.tabularFigures()`). `common.dart` configures 48dp minimum touch targets on `FilledButton`, `OutlinedButton`, and `TextButton`, plus `errorMaxLines: 3` and `helperMaxLines: 3` so labels and validation errors wrap cleanly at 2.0x text scaling inside a 640dp `ReadingWidth`. Semantic live regions announce saved status, recovery phases, and `IssueNotice` errors.
- **Build & Release Flavors:** `android/app/build.gradle.kts` isolates `it` (`com.gopichandretailapps.expenseflow.it`, debug-signed) from release-only `store` (requires `EXPENSEFLOW_STORE_APPLICATION_ID`, monotonic `EXPENSEFLOW_STORE_LAST_VERSION_CODE`, keystore/alias/passwords, and `EXPENSEFLOW_STORE_CERT_SHA256`).
- **Requirements Traceability:**
  - `EF-A / EF-01` (book setup, exact integer minor units, idempotent UUID retry): **verified** (`sqlite_ledger_test.dart`, `expense_form_test.dart`, `ledger_recovery_test.dart`).
  - `EF-B / EF-02` (SQLite v1 -> v2 upgrade, monthly review, currency separation, category archive/reactivate, pagination cursor retention): **verified** (`ledger_pagination_test.dart`, `month_end_test.dart`, `ledger_recovery_test.dart`, `ledger_flows_test.dart`).
  - `EF-C / EF-03` (receipt attachment lifecycle, bounds validation, cascade delete, missing/corrupt relink): **verified** (`ledger_values_test.dart`, `ledger_flows_test.dart`, `ledger_recovery_test.dart`, `large_backup_test.dart`).
  - `EF-D / EF-04` (selected vs. filtered CSV, formula escaping, V1/V2 backup/restore preview/cancel/truncate/interrupt): **verified** (`ledger_csv_test.dart`, `ledger_backup_codec_test.dart`, `ledger_recovery_test.dart`, `large_backup_test.dart`, live emulator walkthrough).
  - `EF-05` (M3 theme, 2.0x text scaling, error focus, semantic feedback): **verified on desktop widgets & emulator screenshots**; physical-device TalkBack/VoiceOver & iOS checks **pending**.
- **Current Limits & Dated Checks:** Baseline runtime verification at `e7f0c8b` (`2026-12-05`) executed `flutter analyze --no-pub`, 23 desktop unit/widget tests (69.92% line coverage), 9 native Android SQLite/UI integration tests on `ExpenseFlow_EFA_API35` in airplane mode, and live DocumentsUI UI walkthrough with screenshot inspection. Subsequent docs-only follow-up (`2026-12-05`) freshly re-verified `flutter analyze --no-pub`, all 23 desktop tests, 130 relative Markdown links/anchors, and local Chromium click-through rendering of `README.md` and `docs/03-ARCHITECTURE.md`. See [Release evidence](RELEASE-EVIDENCE.md) for exact commands, digests, and pending Play/hardware/iOS gates.
