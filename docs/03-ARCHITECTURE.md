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
| Recovery | [ledger_backup.dart](../lib/data/ledger_backup.dart) | Verify a bounded backup, stage it privately, show totals and import transactionally. |
| File transfer | [device_documents.dart](../lib/data/device_documents.dart) | Use the system document chooser for explicit reads and writes. |

## 3. Data and consistency

The singleton book has a stable ID, chosen currency and locale. Setup creates the named category and book in one transaction. A composite foreign key ties an expense to a category belonging to the same book. Foreign keys are enabled at open. Each expense stores a UUID, ISO business date, integer minor units, currency, merchant, optional note, UTC timestamps and revision. Reads use a descending business date and ID with a 50-row keyset cursor.

USD and EUR support two decimal places. JPY supports whole units. The parser accepts ASCII digits and the declared decimal point. It rejects grouping separators, excess precision, zero and amounts above 99,999,999,999 minor units. Business dates are independent of device time-zone changes. [ISO 4217 Maintenance Agency](https://www.six-group.com/en/products-services/financial-information/data-standards.html)

The editor allocates a UUID when it opens. In one transaction, `saveExpense` returns the prior receipt if an existing row with that ID matches the normalized fields. A different payload is a conflict. An unavailable category rejects before insertion. The UI prevents overlapping saves, retains values on recoverable failure and shows confirmation after the transaction returns. A force-stop can lose an unsaved draft.

Corrections, expense deletions and attachment changes require the displayed expense revision. A correction preserves the ID and creation time. Deleting an expense cascades to its receipt. Replacing or removing an image changes the expense revision in the same transaction. Receipt bytes use bounded SQLite BLOBs and stay inside the sandbox. The migration adds the receipt table and preserves existing book, category and expense rows. Archived categories stay visible on historical records and are excluded from new purchases.

Monthly review uses ISO business-date bounds and groups committed minor units by currency and category. Its drill-down applies the same month, currency and category filters to the ledger. The controller retains the failed keyset cursor so a retry appends the same requested page. Selected-record CSV reads the chosen IDs and revisions in one transaction, then previews the count and date range. It uses explicit currencies, decimal and minor-unit columns, quoted text and spreadsheet formula escaping.

## 4. Privacy and recovery

The application sandbox is the local access boundary. Use a private OS profile with the device screen lock. The app covers its Flutter surface on lifecycle loss. Android excludes app data from cloud backup and device transfer. The iOS adapter marks the private ledger directory excluded from backup. Native document pickers grant access to the file the operator chooses. The app makes no remote requests. The operator controls the destination and its provider settings.

Recovery exports use `ExpenseFlow Backup 1`, a SHA-256 digest of the exact UTF-8 JSON payload, and a schema version. The payload declares supported currency exponents and contains the book, categories, expenses and base64 receipt bytes with their IDs and independent hashes. Backups and CSV files are readable by anyone who obtains them. The digest detects damage and does not authenticate the author. There is no password or recovery secret. Keep copies in private storage and delete them through the destination provider when they are no longer needed.

Import bounds the file to 32 MiB and the snapshot to 50,000 rows. It verifies text, currencies, exact minor units, dates, revisions, timestamps and receipt bytes, then loads the rows into a temporary private SQLite database with foreign keys and uniqueness checks. The preview reflects staged data. Only an installation with no book may import. The target transaction checks again before inserting rows. It rejects a second book, even with identical IDs, and never merges or overwrites. A canceled or failed import removes temporary files and startup clears abandoned staging directories. Version 1 backups without receipts remain readable. CSV serves reporting and cannot restore the book.

## 5. Evidence

See [current verification and gaps](10-PROGRESS-AND-HANDOFF.md), [native evidence](RELEASE-EVIDENCE.md) and the [Flutter walkthrough](learning/05-VERTICAL-SLICE-WALKTHROUGH.md).
