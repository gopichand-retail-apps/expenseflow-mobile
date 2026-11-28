import 'dart:typed_data';

import 'package:sqflite/sqflite.dart';

import '../domain/ledger.dart';
import '../domain/ledger_values.dart';
import '../domain/receipt.dart';
import 'schema.dart';

final class SqliteLedger implements LedgerRepository {
  SqliteLedger._(this._db);
  final Database _db;

  static Future<SqliteLedger> open(
    String path, {
    DatabaseFactory? factory,
  }) async {
    try {
      final db = await (factory ?? databaseFactory).openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: ledgerSchemaVersion,
          onConfigure: (db) async {
            await db.execute('PRAGMA foreign_keys = ON');
            await db.rawQuery('PRAGMA secure_delete = ON');
          },
          onCreate: createLedgerSchema,
          onUpgrade: upgradeLedgerSchema,
        ),
      );
      return SqliteLedger._(db);
    } on DatabaseException {
      throw LedgerIssue.storageUnavailable;
    }
  }

  Future<void> close() => _db.close();

  Future<Map<String, List<Map<String, Object?>>>> snapshot({
    required int maxRows,
    required int maxReceiptPayload,
  }) => _storage(
    () => _db.transaction((txn) async {
      final tables = <String, List<Map<String, Object?>>>{};
      var remaining = maxRows;
      for (final table in ledgerTables.keys) {
        final count = Sqflite.firstIntValue(
          await txn.rawQuery('SELECT COUNT(*) FROM $table'),
        )!;
        remaining -= count;
        if (remaining < 0) throw LedgerIssue.fileTooLarge;
        if (table != 'receipt') {
          tables[table] = await txn.query(table, orderBy: 'id');
        }
      }
      final receiptBytes = Sqflite.firstIntValue(
        await txn.rawQuery(
          'SELECT COALESCE(SUM(length(data)), 0) FROM receipt',
        ),
      )!;
      if (receiptBytes > maxReceiptPayload) throw LedgerIssue.fileTooLarge;
      final receipts = await txn.query(
        'receipt',
        columns: ['id', 'expense_id', 'mime', 'sha256'],
        orderBy: 'id',
      );
      tables['receipt'] = [
        for (final row in receipts)
          {...row, 'data': await _receiptBytes(txn, row['id'] as String)},
      ];
      return tables;
    }),
  );

  Future<void> restoreSnapshot(
    Map<String, List<Map<String, Object?>>> tables,
  ) => _storage(
    () => _db.transaction((txn) async {
      if (await _readBook(txn) != null) throw LedgerIssue.bookExists;
      final batch = txn.batch();
      for (final table in ledgerTables.keys) {
        for (final row in tables[table] ?? const <Map<String, Object?>>[]) {
          batch.insert(table, row);
        }
      }
      await batch.commit(noResult: true);
      if ((await txn.rawQuery('PRAGMA foreign_key_check')).isNotEmpty) {
        throw LedgerIssue.invalidBackup;
      }
    }),
  );

  @override
  Future<LedgerSetup?> readSetup() => _storage(() async {
    final book = await _readBook(_db);
    if (book == null) return null;

    final categories = await _db.query(
      'category',
      where: 'book_id = ? AND archived = 0',
      whereArgs: [book.id],
      orderBy: 'normalized_name, id',
    );
    return LedgerSetup(book, categories.map(_category));
  });

  @override
  Future<LedgerSetup> createBook(BookSetup setup) => _storage(
    () => _db.transaction((txn) async {
      if (await _readBook(txn) != null) throw LedgerIssue.bookExists;
      final book = Book(
        id: newRecordId(),
        name: setup.name,
        currency: setup.currency,
      );
      final category = Category(id: newRecordId(), name: setup.categoryName);

      await txn.insert('book', {
        'singleton': 1,
        'id': book.id,
        'name': book.name,
        'currency': book.currency.code,
        'locale': 'en-US',
      });
      await txn.insert('category', {
        'book_id': book.id,
        'id': category.id,
        'name': category.name,
        'normalized_name': normalizedCategoryName(category.name),
      });
      return LedgerSetup(book, [category]);
    }),
  );

  @override
  Future<List<Expense>> readLedger({
    ExpenseCursor? after,
    LedgerPeriod? period,
    String? categoryId,
    Currency? currency,
  }) => _storage(() async {
    final book = await _readBook(_db);
    if (book == null) return [];
    final boundary = after == null
        ? ''
        : ' AND (e.business_date < ? OR (e.business_date = ? AND e.id < ?))';
    final rows = await _db.rawQuery(
      '$_expenseSelect WHERE e.book_id = ?$boundary '
      '${period == null ? '' : 'AND e.business_date BETWEEN ? AND ? '}'
      '${categoryId == null ? '' : 'AND e.category_id = ? '}'
      '${currency == null ? '' : 'AND e.currency = ? '}'
      'ORDER BY e.business_date DESC, e.id DESC LIMIT ?',
      [
        book.id,
        if (after != null) ...[after.date.iso, after.date.iso, after.id],
        if (period != null) ...[period.first, period.last],
        ?categoryId,
        if (currency != null) currency.code,
        ledgerPageSize,
      ],
    );
    return rows.map(_expense).toList(growable: false);
  });

  @override
  Future<Expense> saveExpense(String id, ExpenseDraft draft) => _storage(
    () => _db.transaction((txn) async {
      final book = await _readBook(txn);
      if (book == null) throw LedgerIssue.noBook;
      final previous = await _findExpense(txn, book.id, id);
      if (previous != null) {
        if (!_sameDraft(previous.draft, draft)) throw LedgerIssue.saveConflict;
        return previous;
      }
      await _requireCategory(txn, book.id, draft.categoryId);

      final at = DateTime.now().toUtc();
      await txn.insert('expense', {
        'id': id,
        'book_id': book.id,
        ..._draftColumns(draft),
        'revision': 1,
        'created_at': at.toIso8601String(),
        'updated_at': at.toIso8601String(),
      });
      return (await _findExpense(txn, book.id, id))!;
    }),
  );

  @override
  Future<Expense> editExpense(Expense previous, ExpenseDraft draft) => _storage(
    () => _db.transaction((txn) async {
      final book = await _requireBook(txn);
      final current = await _requireCurrent(txn, book.id, previous);
      if (_sameDraft(current.draft, draft)) return current;
      if (current.draft.categoryId != draft.categoryId) {
        await _requireCategory(txn, book.id, draft.categoryId);
      }
      return _updateExpense(txn, book.id, current, _draftColumns(draft));
    }),
  );

  @override
  Future<void> deleteExpense(Expense previous) => _storage(
    () => _db.transaction((txn) async {
      final book = await _requireBook(txn);
      final current = await _requireCurrent(txn, book.id, previous);
      await txn.delete(
        'expense',
        where: 'book_id = ? AND id = ?',
        whereArgs: [book.id, current.id],
      );
    }),
  );

  @override
  Future<List<CategoryTotal>> review(LedgerPeriod period) => _storage(() async {
    final book = await _requireBook(_db);
    final rows = await _db.rawQuery(
      '''
      SELECT c.id, c.name, c.archived, e.currency, SUM(e.minor_units) AS minor_units, COUNT(*) AS count
      FROM expense e JOIN category c ON c.book_id = e.book_id AND c.id = e.category_id
      WHERE e.book_id = ? AND e.business_date BETWEEN ? AND ?
      GROUP BY e.currency, c.id ORDER BY e.currency, c.normalized_name, c.id
    ''',
      [book.id, period.first, period.last],
    );
    return [
      for (final row in rows)
        (
          category: _category(row),
          currency: Currency.fromCode(row['currency'] as String),
          minorUnits: row['minor_units'] as int,
          count: row['count'] as int,
        ),
    ];
  });

  @override
  Future<List<Category>> readCategories() => _storage(() async {
    final book = await _requireBook(_db);
    final rows = await _db.rawQuery(
      '''
      SELECT c.*, COUNT(e.id) AS usage FROM category c
      LEFT JOIN expense e ON e.book_id = c.book_id AND e.category_id = c.id
      WHERE c.book_id = ? GROUP BY c.id ORDER BY c.archived, c.normalized_name, c.id
    ''',
      [book.id],
    );
    return rows.map(_category).toList(growable: false);
  });

  @override
  Future<void> saveCategory(
    String name, {
    Category? previous,
    bool archived = false,
  }) => _storage(
    () => _db.transaction((txn) async {
      final book = await _requireBook(txn);
      name = requiredText(name, maxCategoryNameLength);
      final normalized = normalizedCategoryName(name);
      final duplicates = await txn.query(
        'category',
        columns: ['id'],
        where: 'book_id = ? AND normalized_name = ? AND id <> ?',
        whereArgs: [book.id, normalized, previous?.id ?? ''],
      );
      if (duplicates.isNotEmpty) throw LedgerIssue.categoryDuplicate;
      final values = {
        'name': name,
        'normalized_name': normalized,
        'archived': archived ? 1 : 0,
      };
      if (previous == null) {
        await txn.insert('category', {
          ...values,
          'id': newRecordId(),
          'book_id': book.id,
        });
      } else {
        final changed = await txn.update(
          'category',
          values,
          where: 'book_id = ? AND id = ? AND name = ? AND archived = ?',
          whereArgs: [
            book.id,
            previous.id,
            previous.name,
            previous.archived ? 1 : 0,
          ],
        );
        if (changed != 1) throw LedgerIssue.categoryChanged;
      }
    }),
  );

  @override
  Future<ReceiptImage?> readReceipt(String receiptId) async {
    final stored = await _storage(
      () => _db.transaction((txn) async {
        final rows = await txn.query(
          'receipt',
          columns: ['mime', 'sha256'],
          where: 'id = ?',
          whereArgs: [receiptId],
        );
        if (rows.isEmpty) return null;
        return (row: rows.single, bytes: await _receiptBytes(txn, receiptId));
      }),
    );
    if (stored == null) return null;
    final image = await ReceiptImage.validate(stored.bytes);
    if (image.mime != stored.row['mime'] ||
        image.sha256Hex != stored.row['sha256']) {
      throw LedgerIssue.invalidReceipt;
    }
    return image;
  }

  @override
  Future<Expense> changeReceipt(Expense previous, ReceiptImage? receipt) =>
      _storage(
        () => _db.transaction((txn) async {
          final book = await _requireBook(txn);
          final current = await _requireCurrent(txn, book.id, previous);
          if (current.receiptId == null && receipt == null) return current;
          await txn.delete(
            'receipt',
            where: 'expense_id = ?',
            whereArgs: [current.id],
          );
          if (receipt != null) {
            await txn.insert('receipt', {
              'id': newRecordId(),
              'expense_id': current.id,
              'data': receipt.bytes,
              'mime': receipt.mime,
              'sha256': receipt.sha256Hex,
            });
          }
          return _updateExpense(txn, book.id, current, {});
        }),
      );

  @override
  Future<List<Expense>> readSelection(Map<String, int> selected) => _storage(
    () => _db.transaction((txn) async {
      final book = await _requireBook(txn);
      final ids = selected.keys.toList(growable: false);
      final expenses = <Expense>[];
      for (var start = 0; start < ids.length; start += 400) {
        final batch = ids.skip(start).take(400).toList(growable: false);
        final keys = List.filled(batch.length, '?').join(',');
        final rows = await txn.rawQuery(
          '$_expenseSelect WHERE e.book_id = ? AND e.id IN ($keys)',
          [book.id, ...batch],
        );
        expenses.addAll(rows.map(_expense));
      }
      if (expenses.length != selected.length ||
          expenses.any((expense) => selected[expense.id] != expense.revision)) {
        throw LedgerIssue.staleExpense;
      }
      expenses.sort((a, b) {
        final byDate = b.draft.date.iso.compareTo(a.draft.date.iso);
        return byDate == 0 ? b.id.compareTo(a.id) : byDate;
      });
      return expenses;
    }),
  );

  static const _expenseSelect = '''
    SELECT e.*, c.name AS category_name, r.id AS receipt_id FROM expense e
    JOIN category c ON c.book_id = e.book_id AND c.id = e.category_id
    LEFT JOIN receipt r ON r.expense_id = e.id
  ''';

  Future<Expense?> _findExpense(
    DatabaseExecutor db,
    String bookId,
    String id,
  ) async {
    final rows = await db.rawQuery(
      '$_expenseSelect WHERE e.book_id = ? AND e.id = ?',
      [bookId, id],
    );
    return rows.isEmpty ? null : _expense(rows.single);
  }

  Future<Book?> _readBook(DatabaseExecutor db) async {
    final rows = await db.query('book', where: 'singleton = 1', limit: 1);
    if (rows.isEmpty) return null;
    final row = rows.single;
    return Book(
      id: row['id'] as String,
      name: row['name'] as String,
      currency: Currency.fromCode(row['currency'] as String),
    );
  }

  Future<Book> _requireBook(DatabaseExecutor db) async =>
      await _readBook(db) ?? (throw LedgerIssue.noBook);

  Future<Expense> _requireCurrent(
    DatabaseExecutor db,
    String bookId,
    Expense previous,
  ) async {
    final current = await _findExpense(db, bookId, previous.id);
    if (current == null || current.revision != previous.revision) {
      throw LedgerIssue.staleExpense;
    }
    return current;
  }

  Future<void> _requireCategory(
    DatabaseExecutor db,
    String bookId,
    String categoryId,
  ) async {
    final categories = await db.query(
      'category',
      columns: ['id'],
      where: 'book_id = ? AND id = ? AND archived = 0',
      whereArgs: [bookId, categoryId],
    );
    if (categories.isEmpty) throw LedgerIssue.categoryUnavailable;
  }

  Map<String, Object?> _draftColumns(ExpenseDraft draft) => {
    'category_id': draft.categoryId,
    'business_date': draft.date.iso,
    'currency': draft.amount.currency.code,
    'minor_units': draft.amount.minorUnits,
    'merchant': draft.merchant,
    'note': draft.note,
  };

  Future<Expense> _updateExpense(
    DatabaseExecutor db,
    String bookId,
    Expense current,
    Map<String, Object?> columns,
  ) async {
    final now = DateTime.now().toUtc();
    await db.update(
      'expense',
      {
        ...columns,
        'revision': current.revision + 1,
        'updated_at':
            (now.isBefore(current.createdAt) ? current.createdAt : now)
                .toIso8601String(),
      },
      where: 'book_id = ? AND id = ?',
      whereArgs: [bookId, current.id],
    );
    return (await _findExpense(db, bookId, current.id))!;
  }

  Future<Uint8List> _receiptBytes(DatabaseExecutor db, String id) async {
    // Avoid placing a full image in a platform CursorWindow.
    const chunkSize = 256 * 1024;
    final bytes = BytesBuilder(copy: false);
    while (true) {
      final rows = await db.rawQuery(
        'SELECT substr(data, ?, ?) AS chunk FROM receipt WHERE id = ?',
        [bytes.length + 1, chunkSize, id],
      );
      if (rows.isEmpty) throw LedgerIssue.missingReceipt;
      final chunk = rows.single['chunk'] as Uint8List;
      bytes.add(chunk);
      if (chunk.length < chunkSize) return bytes.takeBytes();
    }
  }

  Category _category(Map<String, Object?> row) => Category(
    id: row['id'] as String,
    name: row['name'] as String,
    archived: row['archived'] == 1,
    usage: row['usage'] as int? ?? 0,
  );

  Expense _expense(Map<String, Object?> row) => Expense(
    id: row['id'] as String,
    draft: ExpenseDraft(
      date: BusinessDate.parse(row['business_date'] as String),
      amount: Money.fromMinorUnits(
        Currency.fromCode(row['currency'] as String),
        row['minor_units'] as int,
      ),
      categoryId: row['category_id'] as String,
      merchant: row['merchant'] as String,
      note: row['note'] as String? ?? '',
    ),
    categoryName: row['category_name'] as String,
    revision: row['revision'] as int,
    createdAt: DateTime.parse(row['created_at'] as String),
    receiptId: row['receipt_id'] as String?,
  );

  bool _sameDraft(ExpenseDraft a, ExpenseDraft b) =>
      a.date.iso == b.date.iso &&
      a.amount.currency == b.amount.currency &&
      a.amount.minorUnits == b.amount.minorUnits &&
      a.categoryId == b.categoryId &&
      a.merchant == b.merchant &&
      a.note == b.note;

  Future<T> _storage<T>(Future<T> Function() run) async {
    try {
      return await run();
    } on DatabaseException {
      throw LedgerIssue.storageUnavailable;
    }
  }
}
