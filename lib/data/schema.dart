import 'package:sqflite/sqflite.dart';

import '../domain/ledger_values.dart';

const ledgerSchemaVersion = 2;

const ledgerTables = <String, List<String>>{
  'book': ['id', 'singleton', 'name', 'currency', 'locale'],
  'category': ['id', 'book_id', 'name', 'normalized_name', 'archived'],
  'expense': [
    'id',
    'book_id',
    'category_id',
    'business_date',
    'currency',
    'minor_units',
    'merchant',
    'note',
    'revision',
    'created_at',
    'updated_at',
  ],
  'receipt': ['id', 'expense_id', 'mime', 'sha256', 'data'],
};

Future<void> createLedgerSchema(Database db, int version) async {
  final currencies = Currency.values
      .map((currency) => "'${currency.code}'")
      .join(',');
  final batch = db.batch();
  batch.execute('''
    CREATE TABLE book (
      id TEXT PRIMARY KEY NOT NULL,
      singleton INTEGER NOT NULL UNIQUE CHECK (singleton = 1),
      name TEXT NOT NULL CHECK (length(name) BETWEEN 1 AND $maxBookNameLength),
      currency TEXT NOT NULL CHECK (currency IN ($currencies)),
      locale TEXT NOT NULL CHECK (locale = 'en-US')
    )
  ''');
  batch.execute('''
    CREATE TABLE category (
      id TEXT PRIMARY KEY NOT NULL,
      book_id TEXT NOT NULL REFERENCES book(id),
      name TEXT NOT NULL CHECK (length(name) BETWEEN 1 AND $maxCategoryNameLength),
      normalized_name TEXT NOT NULL,
      archived INTEGER NOT NULL DEFAULT 0 CHECK (archived IN (0, 1)),
      UNIQUE (book_id, id),
      UNIQUE (book_id, normalized_name)
    )
  ''');
  batch.execute('''
    CREATE TABLE expense (
      id TEXT PRIMARY KEY NOT NULL,
      book_id TEXT NOT NULL,
      category_id TEXT NOT NULL,
      business_date TEXT NOT NULL CHECK (length(business_date) = 10),
      currency TEXT NOT NULL CHECK (currency IN ($currencies)),
      minor_units INTEGER NOT NULL
        CHECK (typeof(minor_units) = 'integer' AND minor_units BETWEEN 1 AND $maxMinorUnits),
      merchant TEXT NOT NULL CHECK (length(merchant) BETWEEN 1 AND $maxMerchantLength),
      note TEXT CHECK (note IS NULL OR length(note) <= $maxNoteLength),
      revision INTEGER NOT NULL CHECK (revision >= 1),
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL,
      FOREIGN KEY (book_id, category_id) REFERENCES category(book_id, id)
    )
  ''');
  batch.execute(
    'CREATE INDEX expense_by_date ON expense (book_id, business_date DESC, id DESC)',
  );
  batch.execute(
    'CREATE INDEX expense_by_category ON expense (book_id, category_id, business_date)',
  );
  await batch.commit(noResult: true);
  if (version >= 2) await upgradeLedgerSchema(db, 1, version);
}

Future<void> upgradeLedgerSchema(
  Database db,
  int oldVersion,
  int newVersion,
) async {
  if (oldVersion < 2 && newVersion >= 2) {
    await db.execute('''
      CREATE TABLE receipt (
        id TEXT PRIMARY KEY NOT NULL,
        expense_id TEXT NOT NULL UNIQUE REFERENCES expense(id) ON DELETE CASCADE,
        mime TEXT NOT NULL CHECK (mime IN ('image/jpeg', 'image/png')),
        sha256 TEXT NOT NULL CHECK (length(sha256) = 64),
        data BLOB NOT NULL CHECK (typeof(data) = 'blob' AND length(data) BETWEEN 1 AND 8388608)
      )
    ''');
  }
}
