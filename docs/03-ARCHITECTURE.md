# ExpenseFlow architecture

## 1. Scope and design

ExpenseFlow implements the approved single-device ledger. The operator creates a book or restores one during setup. The book supplies the default currency for new records. Each purchase stores its own currency and may have one private receipt image. ExpenseFlow runs offline and owns its purchases, categories and receipts.

The paper-ledger layout uses warm surfaces, forest green actions and tabular amounts. Setup leads to the empty ledger, then the editor and committed detail. The handset layout stacks inputs and keeps Save above the keyboard. Larger windows use a readable 640 logical-pixel column. Dark colors follow the OS. The typed adapter loads authored strings from the bundled catalog. This slice declares en-US and displays ISO business dates and currency codes.

## 2. Components and ownership

```mermaid
flowchart LR
  Form["Setup and expense editor"] --> VM["LedgerController"]
  VM --> Contract["LedgerRepository"]
  Contract --> SQLite["SqliteLedger · app-private SQLite"]
  SQLite --> Read["Committed ledger and detail"]
```

| Owner | Source | Responsibility |
| --- | --- | --- |
| Validation | [ledger_values.dart](../lib/domain/ledger_values.dart) | Validate date, parse exact minor units, generate draft IDs |
| Contract | [ledger.dart](../lib/domain/ledger.dart) | Book setup, entries, read cursor and transactional save |
| Persistence | [sqlite_ledger.dart](../lib/data/sqlite_ledger.dart) | Commit revisions, receipt changes and snapshot imports. Read selected rows and monthly totals. |
| Schema | [schema.dart](../lib/data/schema.dart) | Initialize version 2, upgrade version 1 and enforce scoped keys, amounts and indexes. |
| Presentation | [lib/ui](../lib/ui) | Material 3 screens, validation focus, committed rows and recovery |
| Storage path | [private_path.dart](../lib/data/private_path.dart) | Native private directory per platform |
| Recovery | [ledger_backup.dart](../lib/data/ledger_backup.dart), [ledger_archive_format.dart](../lib/data/ledger_archive_format.dart), [ledger_archive_rows.dart](../lib/data/ledger_archive_rows.dart) | Stream a consistent book, validate in private SQLite, preview exact counts and totals, and import in one transaction. |
| Reporting | [monthly_review.dart](../lib/ui/monthly_review.dart), [ledger_export.dart](../lib/ui/ledger_export.dart), [ledger_csv.dart](../lib/data/ledger_csv.dart) | Apply month, merchant, category and currency to review and CSV workflows. |
| File transfer | [device_documents.dart](../lib/data/device_documents.dart), [Android MainActivity](../android/app/src/main/kotlin/com/gopichandretailapps/expenseflow/MainActivity.kt) | Use the system document chooser for explicit reads and writes. Detect an interrupted Android request after relaunch. |

## 3. Data and consistency

The singleton book has a stable ID, chosen currency and locale. Setup creates the named category and book in one transaction. A composite foreign key ties an expense to a category belonging to the same book. Foreign keys are enabled at open. Each expense stores a UUID, ISO business date, integer minor units, currency, merchant, optional note, UTC timestamps and revision. Reads use a descending business date and ID with a 50-row keyset cursor.

USD and EUR support two decimal places. JPY supports whole units. The parser accepts ASCII digits and the declared decimal point. It rejects grouping separators, excess precision, zero and amounts above 99,999,999,999 minor units. Business dates are independent of device time-zone changes. [ISO 4217 Maintenance Agency](https://www.six-group.com/en/products-services/financial-information/data-standards.html)

The editor allocates a UUID when it opens. In one transaction, `saveExpense` returns the prior receipt if an existing row with that ID matches the normalized fields. A different payload is a conflict. An unavailable category rejects before insertion. The UI prevents overlapping saves, retains values on recoverable failure and shows confirmation after the transaction returns. A force-stop can lose an unsaved draft.

Corrections, expense deletions and attachment changes require the displayed expense revision. A correction preserves the ID and creation time. Deleting an expense cascades to its receipt. Replacing or removing an image changes the expense revision in the same transaction. Receipt bytes use bounded SQLite BLOBs and stay inside the sandbox. The migration adds the receipt table and preserves existing book, category and expense rows. Archived categories stay visible on historical records and are excluded from new purchases.

Monthly review applies ISO business-date bounds and an optional literal merchant substring before grouping committed minor units by currency and category. Merchant matching ignores ASCII letter case and matches other characters literally. The whole-month, currency and category drill-downs carry that search into the ledger. The controller retains the failed keyset cursor so a retry appends the same requested page.

A ledger drill-down with a month and currency offers **Export filtered month and currency**. The same SQLite predicate and keyset order read every matching page in one transaction. The app writes those pages to a private CSV before presenting the applied scope, row count, date span, totals, columns and privacy disclosure. The separate **Export selected** action checks the chosen IDs and revisions in one transaction and previews how many selected rows are outside the visible scope, including their currencies. Both routes write explicit currency, decimal and minor-unit columns, quote text and escape spreadsheet formulas. Receipt content and references are excluded. Approving the preview opens the native destination chooser. The app reports cancellation separately from a completed file-picker save.

When the final active category is archived, the ledger shows why recording needs a category and opens the existing category management route. After creation or reactivation, **Continue to record expense** opens the editor with the current active categories. SQLite keeps the original category IDs, archived flags and amounts for earlier purchases.

## 4. Privacy and recovery

The application sandbox is the local access boundary. Use a private OS profile with the device screen lock. The app covers its Flutter surface on lifecycle loss. Android excludes app data from cloud backup and device transfer. The iOS adapter marks the private ledger directory excluded from backup. Native document pickers grant access to the file the operator chooses. The app makes no remote requests. The operator controls the destination and its provider settings.

Recovery exports use `ExpenseFlow Backup 2\n` followed by a sequence of frames. A frame begins with a 4-byte unsigned big-endian length and contains one UTF-8 JSON object of up to 16 KiB. The manifest frame records schema version 2, currency exponents and the counts for book, category, expense and receipt. Rows follow in that table order and sort by ID within each table. Each receipt frame carries its ID, expense reference, MIME type, SHA-256 and byte length, followed immediately by those raw image bytes. The final 32 bytes are the SHA-256 of all preceding bytes, including the header and record lengths. The reader requires an exact end of file after that digest.

The source snapshot uses one SQLite transaction. Row queries and inserts are bounded to batches of 128 metadata records. SQLite reads one receipt at a time through 256 KiB BLOB slices. The encoded receipt is capped at 8 MiB and validation applies the existing 16 megapixel limit. The archive reader and native import bridge use 64 KiB I/O buffers. V2 has no 32 MiB archive cap or 50,000-row cap. The Android picker copy keeps 8 MiB free for the sandbox. Before staging and commit, Android checks for enough space for the incoming copy plus the larger of 8 MiB or 25 percent for database overhead and journals. This estimate is conservative and free space may change while SQLite writes. Import uses the existing rollback on write failure. After validation the private input copy is removed before preview.

Restore copies the chosen file into private storage. It validates the manifest, framing, fields, digests, ledger values, foreign keys and uniqueness into a temporary SQLite database. It only shows a preview after the full input validates. The target transaction requires an empty book, rechecks that condition at commit time and copies the validated rows in batches. An occupied target can preview another book. Cancellation or failure rolls back any uncommitted writes. Closing the preview removes private staging and startup sweeps abandoned transfers after process death. Android attempts to remove a newly created output when a provider write fails. A provider may leave an incomplete output after interruption. The archive integrity check rejects that file.

Android persists only a document request number before handing off to DocumentsUI. The live Flutter caller and selected URI have the lifetime of the activity. A replacement activity discards late results, sweeps abandoned private staging on startup and tells the operator to choose the file again or restart export. A normal picker cancellation returns to the open workflow. An interrupted export can leave an incomplete copy at the selected provider. The message asks the operator to inspect that destination.

The stored SQLite schema stays at version 2 and the existing additive migration from version 1 still applies. The app reads V1 archives from either schema under the legacy 32 MiB and 50,000-row limits. Older app builds require a V1 archive. The current app writes V2, so an intact V2 recovery copy requires a V2-capable app. Backups and CSV files are readable by anyone who obtains them. There is no password or recovery secret. The digest detects accidental damage. Use a destination under the owner's control, and manage exported copies through that provider. [Android document access](https://developer.android.com/training/data-storage/shared/documents-files) · [Apple document picker](https://developer.apple.com/documentation/uikit/uidocumentpickerviewcontroller)

## 5. Evidence

Android `it` and `store` flavors share the offline ledger and manifest. IT keeps the existing synthetic package and debug key. Store builds are release-only and require an explicit package, a higher versionCode and an unlocked upload key matching the configured certificate fingerprint. Switching package IDs creates a distinct sandbox. Moving a book between those installations uses the verified backup and fresh-target restore flow. The SQLite schema and existing v1-to-v2 migration apply to both flavors.

See [current verification and gaps](10-PROGRESS-AND-HANDOFF.md), [native evidence](RELEASE-EVIDENCE.md) and the [Flutter walkthrough](learning/05-VERTICAL-SLICE-WALKTHROUGH.md).
