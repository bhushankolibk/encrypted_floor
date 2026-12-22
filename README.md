# encrypted_floor

A Floor-style SQLite ORM for Flutter with AES-256 full-database encryption
(SQLCipher). It does not depend on `floor`.

**Requirements:** Dart 3.0 or later (Flutter 3.10+). Android, iOS, macOS.

## Install

```yaml
dependencies:
  encrypted_floor: ^1.0.0

dev_dependencies:
  build_runner: ^2.4.5
```

### Android

`android/app/proguard-rules.pro` (required for release builds):

```
-keep class net.sqlcipher.** { *; }
```

Set `minSdk` to at least 23. Exclude secure storage from Auto Backup (or set
`android:allowBackup="false"`), because a restored file cannot be decrypted
without the device-bound key.

> Before releasing to Google Play, check that your APK passes the 16 KB page
> size requirement. The legacy `android-database-sqlcipher` native library does
> not; `net.zetetic:sqlcipher-android` does. Which one you get depends on the
> `sqflite_sqlcipher` version that resolves.

### macOS

Enable the **Keychain Sharing** capability so the key can be stored.

## Quick start

Entity (`note.dart`):

```dart
@Entity(tableName: 'notes')
class Note {
  Note({this.id, required this.title});

  @PrimaryKey(autoGenerate: true)
  final int? id;
  final String title;
}
```

DAO (`note_dao.dart`):

```dart
@dao
abstract class NoteDao {
  @Query('SELECT * FROM notes WHERE id = :id')
  Future<Note?> findById(int id);

  @Insert(onConflict: OnConflictStrategy.replace)
  Future<int> insertNote(Note note);
}
```

Database (`app_database.dart`):

```dart
import 'package:encrypted_floor/encrypted_floor.dart';
import 'note.dart';
import 'note_dao.dart';

part 'app_database.g.dart';

@Database(version: 1, entities: [Note])
abstract class AppDatabase extends EncryptedFloorDatabase {
  NoteDao get noteDao;
}
```

Generate and open:

```sh
dart run build_runner build --delete-conflicting-outputs
```

```dart
WidgetsFlutterBinding.ensureInitialized();
// Encrypted by default (key stored in Android Keystore / iOS Keychain):
final db = await $AppDatabaseBuilder('app.db').build();
// With your own password:
final db2 = await $AppDatabaseBuilder('other.db').build(customPassword: 's3cret');
// Or unencrypted (plain SQLite):
final db3 = await $AppDatabaseBuilder('plain.db').build(encrypted: false);
```

## Supported

| Feature | Notes |
| --- | --- |
| Column types | `int`, `double`, `bool` (0/1), `String`, `Uint8List`, enums (by index), nullable |
| Converters | database, DAO, entity, field, query method |
| `@Query` returns | `Future<T?>`, `Future<List<T>>`, `Future<int?>` and other scalars, `Future<void>` |
| `IN (:ids)` | pass a `List` |
| `@insert` / `@update` / `@delete` | single entity or `List` |
| Migrations | `addMigrations([Migration(1, 2, (db) async {...})])` |

**Not supported in 1.0:** `Stream` queries, `@transaction`, `@DatabaseView`,
foreign keys, indices, composite primary keys, `Callback`.

A version bump without a matching migration throws; data is never dropped.

## Migrating from floor

| floor | encrypted_floor |
| --- | --- |
| `package:floor/floor.dart` | `package:encrypted_floor/encrypted_floor.dart` |
| `floor_generator` dev dependency | remove it |
| `import 'package:sqflite/sqflite.dart' as sqflite;` | remove it |
| `sqflite.Database` in migrations | `SqlDatabase` |
| `extends FloorDatabase` | unchanged |
| `$FloorAppDatabase.databaseBuilder('a.db').build()` | unchanged |
| `OnConflictStrategy.replace` | unchanged |
| `Stream<T>` queries | replace with `Future<T>` and reload |

### Existing unencrypted data

Changing imports does **not** encrypt an existing Floor file, and opening it
with a key fails. Export it once into a new file name. Test this on a copy of
real data first; it needs `sqflite_sqlcipher` as a direct dependency.

```dart
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:sqflite_sqlcipher/sqflite.dart';

Future<void> encryptExisting() async {
  final dir = await getDatabasesPath();
  final oldPath = p.join(dir, 'app.db');
  const newName = 'app_secure.db';
  final newPath = p.join(dir, newName);
  if (!await File(oldPath).exists()) return;

  // A leftover from an interrupted run is incomplete: start again.
  if (await File(newPath).exists()) await File(newPath).delete();

  final key = await KeyManager().getOrCreateKey(newName);
  final plain = await openDatabase(oldPath);
  final version = await plain.getVersion();
  await plain.execute("ATTACH DATABASE ? AS enc KEY ?", [newPath, key]);
  await plain.rawQuery("SELECT sqlcipher_export('enc')");
  await plain.execute('PRAGMA enc.user_version = $version');
  await plain.execute('DETACH DATABASE enc');
  await plain.close();
  await File(oldPath).delete();
}
```

Then build with `$FloorAppDatabase.databaseBuilder('app_secure.db')`.

## Security notes

- The key is 32 bytes from `Random.secure()`, stored via
  `flutter_secure_storage`. SQLCipher uses it as a passphrase.
- Deleting the key makes the data unrecoverable. If the file exists without a
  key, `KeyUnavailableException` is thrown instead of creating a new key.
- A hard-coded `customPassword` can be extracted from your app binary.
- Encryption protects data at rest, not data on a compromised running device.

## Publishing

1. Replace the `your-username` URLs in `pubspec.yaml`.
2. Check that the name is free on pub.dev.
3. `flutter pub get && flutter analyze && flutter test`
4. Run the example on a real device (`cd example && flutter create . && dart run build_runner build`).
5. Commit, then `dart pub publish --dry-run` and fix every warning.
6. `dart pub publish` and sign in when prompted. A published version cannot be
   deleted, only retracted.
