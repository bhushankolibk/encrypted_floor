// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'app_database.dart';

// **************************************************************************
// EncryptedFloorGenerator
// **************************************************************************

// ignore_for_file: type=lint, unnecessary_non_null_assertion, unused_element

class $AppDatabaseBuilder {
  $AppDatabaseBuilder([this.name = 'app_database.db']);

  final String name;
  final List<Migration> _migrations = [];

  $AppDatabaseBuilder addMigrations(List<Migration> migrations) {
    _migrations.addAll(migrations);
    return this;
  }

  Future<AppDatabase> build({
    bool encrypted = true,
    String? customPassword,
    KeyManager? keyManager,
  }) async {
    final db = _$AppDatabase();
    db.database = await openEncryptedDatabase(
      name: name,
      version: 1,
      migrations: _migrations,
      encrypted: encrypted,
      customPassword: customPassword,
      keyManager: keyManager,
      schema: const [
        'CREATE TABLE IF NOT EXISTS `notes` (`id` INTEGER PRIMARY KEY AUTOINCREMENT, `title` TEXT NOT NULL, `body` TEXT, `pinned` INTEGER NOT NULL, `created_at` INTEGER NOT NULL)',
      ],
    );
    return db;
  }
}

/// Floor-compatible entry point.
class $FloorAppDatabase {
  static $AppDatabaseBuilder databaseBuilder(String name) =>
      $AppDatabaseBuilder(name);

  static $AppDatabaseBuilder inMemoryDatabaseBuilder() =>
      $AppDatabaseBuilder(':memory:');
}

class _$AppDatabase extends AppDatabase {
  NoteDao? _noteDao;

  @override
  NoteDao get noteDao => _noteDao ??= _$NoteDao(database);
}

List<Object?> _$NoteValues(Note item) => [
      item.id,
      item.title,
      item.body,
      (item.pinned ? 1 : 0),
      DateTimeConverter().encode(item.createdAt),
    ];

Note _$NoteFromRow(Map<String, Object?> row) => Note(
      id: row['id'] as int?,
      title: row['title'] as String,
      createdAt: DateTimeConverter().decode(row['created_at'] as int),
      body: row['body'] as String?,
      pinned: (row['pinned'] as int) != 0,
    );

class _$NoteDao extends NoteDao {
  _$NoteDao(this._db);

  final SqlDatabase _db;

  @override
  Future<List<Note>> findAll() async {
    final rows = await _db.rawQuery(
        'SELECT * FROM notes ORDER BY pinned DESC, created_at DESC', []);
    return rows.map(_$NoteFromRow).toList();
  }

  @override
  Future<Note?> findById(int id) async {
    final rows = await _db.rawQuery('SELECT * FROM notes WHERE id = ?', [id]);
    if (rows.isEmpty) return null;
    return _$NoteFromRow(rows.first);
  }

  @override
  Future<int?> count() async {
    final rows = await _db.rawQuery('SELECT COUNT(*) FROM notes', []);
    if (rows.isEmpty) return null;
    final value = rows.first.values.first;
    return value as int?;
  }

  @override
  Future<void> deleteByIds(List<int> ids) async {
    await _db.rawDelete(
        'DELETE FROM notes WHERE id IN (' +
            List.filled(ids.length, '?').join(', ') +
            ')',
        [...ids]);
  }

  @override
  Future<int> insertNote(Note note) async {
    return _db.rawInsert(
        'INSERT OR REPLACE INTO `notes` (`id`, `title`, `body`, `pinned`, `created_at`) VALUES (?, ?, ?, ?, ?)',
        _$NoteValues(note));
  }

  @override
  Future<List<int>> insertNotes(List<Note> notes) async {
    return await _db.transaction((txn) async {
      final ids = <int>[];
      for (final item in notes) {
        ids.add(await txn.rawInsert(
            'INSERT OR ABORT INTO `notes` (`id`, `title`, `body`, `pinned`, `created_at`) VALUES (?, ?, ?, ?, ?)',
            _$NoteValues(item)));
      }
      return ids;
    });
  }

  @override
  Future<int> updateNote(Note note) async {
    return _db.rawUpdate(
        'UPDATE OR ABORT `notes` SET `title` = ?, `body` = ?, `pinned` = ?, `created_at` = ? WHERE `id` = ?',
        [
          note.title,
          note.body,
          (note.pinned ? 1 : 0),
          DateTimeConverter().encode(note.createdAt),
          note.id
        ]);
  }

  @override
  Future<void> deleteNote(Note note) async {
    await _db.rawDelete('DELETE FROM `notes` WHERE `id` = ?', [note.id]);
  }
}
