import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqflite_sqlcipher/sqflite.dart' as sqflite;

import 'key_manager.dart';

/// The underlying SQLCipher database. Named to avoid clashing with @Database.
typedef SqlDatabase = sqflite.Database;

/// A database or transaction.
typedef SqlExecutor = sqflite.DatabaseExecutor;

/// Base class of every annotated database.
abstract class EncryptedFloorDatabase {
  late final SqlDatabase database;

  Future<void> close() => database.close();
}

/// Lets `extends FloorDatabase` keep working after migration.
typedef FloorDatabase = EncryptedFloorDatabase;

/// Upgrades the schema from [startVersion] to [endVersion].
class Migration {
  const Migration(this.startVersion, this.endVersion, this.migrate);

  final int startVersion;
  final int endVersion;
  final Future<void> Function(SqlDatabase database) migrate;
}

/// Chains [migrations] from [from] to [to], taking the longest step each time.
List<Migration> migrationPath(int from, int to, List<Migration> migrations) {
  final path = <Migration>[];
  var current = from;
  while (current < to) {
    Migration? best;
    for (final m in migrations) {
      if (m.startVersion == current &&
          m.endVersion > current &&
          m.endVersion <= to &&
          (best == null || m.endVersion > best.endVersion)) {
        best = m;
      }
    }
    if (best == null) {
      throw StateError('No migration from version $current towards $to.');
    }
    path.add(best);
    current = best.endVersion;
  }
  return path;
}

/// Used by generated code. Opens the database and creates its tables.
///
/// Encryption is enabled by default ([encrypted] = `true`). Set [encrypted] to
/// `false` to open a plain, unencrypted SQLite database without using
/// [KeyManager] or [customPassword].
Future<SqlDatabase> openEncryptedDatabase({
  required String name,
  required int version,
  required List<String> schema,
  List<Migration> migrations = const [],
  bool encrypted = true,
  String? customPassword,
  KeyManager? keyManager,
}) async {
  if (!encrypted && customPassword != null) {
    throw ArgumentError(
      'customPassword cannot be provided when encrypted is false.',
    );
  }
  if (encrypted && customPassword != null && customPassword.isEmpty) {
    // SQLCipher treats an empty password as "no encryption".
    throw ArgumentError.value(customPassword, 'customPassword', 'is empty');
  }
  final inMemory = name == ':memory:';
  final path =
      inMemory || p.isAbsolute(name)
          ? name
          : p.join(await sqflite.getDatabasesPath(), name);

  final String? password;
  if (!encrypted) {
    password = null;
  } else {
    final keys = keyManager ?? KeyManager();
    password =
        customPassword ??
        (inMemory
            ? keys.generateKey()
            : await keys.getOrCreateKey(
              name,
              createIfMissing: !await File(path).exists(),
            ));
  }

  return sqflite.openDatabase(
    path,
    password: password,
    version: version,
    singleInstance: !inMemory,
    onCreate: (db, _) async {
      for (final statement in schema) {
        await db.execute(statement);
      }
    },
    onUpgrade: (db, from, to) async {
      for (final migration in migrationPath(from, to, migrations)) {
        await migration.migrate(db);
      }
    },
    onDowngrade: (db, from, to) async {
      throw StateError('Cannot downgrade database from $from to $to.');
    },
  );
}
