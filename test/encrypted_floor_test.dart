import 'dart:convert';

import 'package:encrypted_floor/encrypted_floor.dart';
import 'package:encrypted_floor/src/generator/dao_generator.dart';
import 'package:encrypted_floor/src/generator/sql_mapper.dart';
import 'package:flutter_test/flutter_test.dart';

class MemoryKeyStore implements KeyStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

final note = EntityModel(
  className: 'Note',
  tableName: 'notes',
  fields: const [
    FieldModel(
      name: 'id',
      column: 'id',
      type: ValueType('int', Kind.integer, nullable: true),
      isPrimaryKey: true,
      autoGenerate: true,
    ),
    FieldModel(
      name: 'title',
      column: 'title',
      type: ValueType('String', Kind.text),
    ),
    FieldModel(
      name: 'pinned',
      column: 'pinned',
      type: ValueType('bool', Kind.boolean),
    ),
  ],
  ctorParams: const [CtorParam('id'), CtorParam('title'), CtorParam('pinned')],
);

void main() {
  group('KeyManager', () {
    test('generates 32 random bytes as base64url', () {
      final keys = KeyManager(store: MemoryKeyStore());
      expect(base64Url.decode(keys.generateKey()).length, 32);
      expect(keys.generateKey() == keys.generateKey(), false);
    });

    test('reuses the stored key', () async {
      final keys = KeyManager(store: MemoryKeyStore());
      final first = await keys.getOrCreateKey('a.db');
      expect(await keys.getOrCreateKey('a.db'), first);
    });

    test('concurrent opens share one key', () async {
      final keys = KeyManager(store: MemoryKeyStore());
      final both = await Future.wait([
        keys.getOrCreateKey('b.db'),
        keys.getOrCreateKey('b.db'),
      ]);
      expect(both.first, both.last);
    });

    test('will not invent a key for an existing database', () async {
      final keys = KeyManager(store: MemoryKeyStore());
      await expectLater(
        keys.getOrCreateKey('c.db', createIfMissing: false),
        throwsA(isA<KeyUnavailableException>()),
      );
    });
  });

  group('migrationPath', () {
    Future<void> noop(SqlDatabase _) async {}

    test('chains steps and prefers the longest', () {
      final path = migrationPath(1, 4, [
        Migration(1, 2, noop),
        Migration(1, 3, noop),
        Migration(3, 4, noop),
      ]);
      expect(path.map((m) => m.endVersion).toList(), [3, 4]);
    });

    test('fails when a step is missing', () {
      expect(() => migrationPath(1, 3, []), throwsA(isA<StateError>()));
    });
  });

  group('SQL mapping', () {
    test('binds named parameters and skips literals and comments', () {
      final query = parseQuery(
        "SELECT * FROM t WHERE a = :a AND b = ':no' -- :no\n AND c = :a",
      );
      expect(query.params, ['a', 'a']);
      expect(query.segments.length, 3);
      expect(query.verb, 'SELECT');
    });

    test('rejects raw placeholders', () {
      expect(
        () => parseQuery('SELECT * FROM t WHERE a = ?'),
        throwsA(isA<MappingError>()),
      );
    });

    test('builds CREATE TABLE', () {
      expect(
        createTableSql(note),
        'CREATE TABLE IF NOT EXISTS `notes` '
        '(`id` INTEGER PRIMARY KEY AUTOINCREMENT, '
        '`title` TEXT NOT NULL, `pinned` INTEGER NOT NULL)',
      );
    });

    test('maps bool to 0/1', () {
      const type = ValueType('bool', Kind.boolean);
      expect(encodeValue('x', type), '(x ? 1 : 0)');
      expect(decodeValue('x', type), '(x as int) != 0');
    });
  });

  group('code generation', () {
    test('expands list parameters', () {
      final code = generateDao(
        const DaoModel('NoteDao', [
          QueryMethod(
            'remove',
            'Future<void> remove(List<int> ids)',
            sql: 'DELETE FROM notes WHERE id IN (:ids)',
            params: [
              ParamModel('ids', ValueType('int', Kind.integer), isList: true),
            ],
            result: ResultKind.nothing,
          ),
        ]),
      );
      expect(code, contains('List.filled(ids.length'));
      expect(code, contains('[...ids]'));
    });

    test('emits builder, Floor alias and mapper', () {
      final code = generateDatabase(
        DatabaseModel(
          className: 'AppDatabase',
          version: 1,
          entities: [note],
          daoGetters: const {},
        ),
      );
      expect(code, contains(r'class $AppDatabaseBuilder'));
      expect(code, contains('bool encrypted = true'));
      expect(code, contains('encrypted: encrypted,'));
      expect(code, contains(r'class $FloorAppDatabase'));
      expect(code, contains(r'Note _$NoteFromRow'));
    });

    test('openEncryptedDatabase rejects customPassword when unencrypted', () async {
      await expectLater(
        openEncryptedDatabase(
          name: ':memory:',
          version: 1,
          schema: const [],
          encrypted: false,
          customPassword: 'secret',
        ),
        throwsA(isA<ArgumentError>()),
      );
    });
  });
}
