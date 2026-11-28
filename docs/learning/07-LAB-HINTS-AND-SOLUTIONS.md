# Business-purpose exercise hints

1. Trace note from controller to draft to SQL and back to expense detail.
2. Choose one normalization and length rule and apply it in the domain.
3. Add a nullable column in a version-1 to version-2 upgrade callback. Include it in a fresh schema.
4. Add the new value to the duplicate-command payload comparison.
5. Start a migration test with a version-1 expense. Open through the version-2 repository and verify its ID, amount, date and null purpose. Write a second expense with a purpose and verify both records after reopen.

The checkpoint takes an owner-authored change and a passing migration test.
