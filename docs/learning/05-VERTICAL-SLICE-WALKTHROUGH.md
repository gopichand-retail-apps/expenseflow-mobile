# Follow a purchase from Flutter to SQLite

Start with Dart's nullable types, named parameters and Futures. Read the domain, then the screen and repository.

| Step | Entry point | What to observe |
| --- | --- | --- |
| Validate the edit | [ExpenseFormPage](../../lib/ui/expense_form.dart) | Text controllers hold the draft. Validation focuses the first invalid input before constructing an immutable expense. |
| Create command identity | [Money.parse and newRecordId](../../lib/domain/ledger_values.dart) | Decimal text becomes integer minor units. The UUID lives with the route's State, so a retry uses the same identity. |
| Await the operation | [LedgerController](../../lib/ui/ledger_controller.dart) | The Future completes with a receipt or typed storage failure. The form checks `mounted` before acting on the route after await. |
| Commit | [SqliteLedger.saveExpense](../../lib/data/sqlite_ledger.dart) | SQLite checks the book and category, then commits one row. Repeating an identical UUID and payload returns the same timestamp and revision. |
| Refresh the list | [LedgerPage](../../lib/ui/ledger_page.dart) | Navigation returns the committed record and the controller reloads ledger rows. A `ListenableBuilder` redraws the list. |
| Prove exact storage | [Native test](../../integration_test/sqlite_ledger_test.dart) and [launcher acceptance](../../tools/verify_ef_a.py) | Inspect the stored integer and stable ID after reopening SQLite and after a cold launch. |

Flutter widgets are immutable configurations. Mounted Element identity keeps State and its text controllers between rebuilds. RenderObjects lay out and paint. Constraints flow down, sizes come back up, and the parent positions children. React Native props are a useful comparison for widget configuration. React State and Flutter State have different lifecycles, and `mounted` does not cancel the storage Future.

In DevTools, put a breakpoint at `_save` and before `txn.insert`. Submit `12.34` and inspect `minorUnits` and the UUID. Repeat with the storage failure test and confirm the UUID is reused. In Flutter Inspector, narrow the view and follow the constraints around the scrollable form above its bottom button.

Independent exercise: add an optional business-purpose field. Keep version-1 rows readable and add a focused test that writes a value and reads it after reopening. The [hints](07-LAB-HINTS-AND-SOLUTIONS.md) are separate. At the checkpoint, explain the difference between a pending Future and a committed receipt, then demonstrate the migration you wrote.

[Flutter architecture](https://docs.flutter.dev/resources/architectural-overview) · [Dart asynchronous programming](https://dart.dev/language/async) · [Flutter Inspector](https://docs.flutter.dev/tools/devtools/inspector)
