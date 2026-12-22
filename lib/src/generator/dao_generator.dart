/// Pure Dart: turns parsed models into source code.
library;

import 'sql_mapper.dart';

class FieldModel {
  const FieldModel({
    required this.name,
    required this.column,
    required this.type,
    this.isPrimaryKey = false,
    this.autoGenerate = false,
  });

  final String name;
  final String column;
  final ValueType type;
  final bool isPrimaryKey;
  final bool autoGenerate;
}

class CtorParam {
  const CtorParam(this.field, {this.named = false});

  final String field;
  final bool named;
}

class EntityModel {
  EntityModel({
    required this.className,
    required this.tableName,
    required this.fields,
    required this.ctorParams,
  }) {
    final keys = fields.where((f) => f.isPrimaryKey).length;
    if (keys != 1) {
      throw MappingError(
        '$className needs exactly one @PrimaryKey field, found $keys.',
      );
    }
    final columns = <String>{};
    for (final f in fields) {
      if (!columns.add(f.column.toLowerCase())) {
        throw MappingError('$className has two columns named "${f.column}".');
      }
      if (f.autoGenerate && f.type.sqlType != 'INTEGER') {
        throw MappingError(
          '$className.${f.name}: autoGenerate requires an int column.',
        );
      }
    }
  }

  final String className;
  final String tableName;
  final List<FieldModel> fields;
  final List<CtorParam> ctorParams;

  FieldModel get key => fields.firstWhere((f) => f.isPrimaryKey);
}

class ParamModel {
  const ParamModel(this.name, this.type, {this.isList = false});

  final String name;

  /// The element type when [isList] is true.
  final ValueType type;
  final bool isList;
}

sealed class DaoMethod {
  const DaoMethod(this.name, this.signature);

  final String name;

  /// Declaration without annotations, e.g. `Future<void> add(Note note)`.
  final String signature;
}

enum ResultKind { nothing, single, list }

class QueryMethod extends DaoMethod {
  const QueryMethod(
    super.name,
    super.signature, {
    required this.sql,
    required this.params,
    required this.result,
    this.entity,
    this.scalar,
  });

  final String sql;
  final List<ParamModel> params;
  final ResultKind result;

  /// Set when rows map to an entity; otherwise [scalar] is set.
  final EntityModel? entity;
  final ValueType? scalar;
}

enum WriteKind { insert, update, delete }

enum WriteReturn { nothing, value, list }

class WriteMethod extends DaoMethod {
  const WriteMethod(
    super.name,
    super.signature, {
    required this.kind,
    required this.entity,
    required this.paramName,
    required this.isList,
    required this.returns,
    this.onConflict = 'ABORT',
  });

  final WriteKind kind;
  final EntityModel entity;
  final String paramName;
  final bool isList;
  final WriteReturn returns;
  final String onConflict;
}

class DaoModel {
  const DaoModel(this.className, this.methods);

  final String className;
  final List<DaoMethod> methods;
}

class DatabaseModel {
  const DatabaseModel({
    required this.className,
    required this.version,
    required this.entities,
    required this.daoGetters,
  });

  final String className;
  final int version;
  final List<EntityModel> entities;

  /// Getter name to DAO.
  final Map<String, DaoModel> daoGetters;
}

String createTableSql(EntityModel entity) {
  final columns = entity.fields.map((f) {
    final sql = StringBuffer('${quoteId(f.column)} ${f.type.sqlType}');
    if (f.isPrimaryKey) {
      sql.write(' PRIMARY KEY');
      if (f.autoGenerate) sql.write(' AUTOINCREMENT');
    }
    final storesNull = f.type.converter?.dbNullable ?? false;
    // A nullable Dart id is normal for generated keys.
    if (!f.type.nullable && !storesNull) sql.write(' NOT NULL');
    return sql.toString();
  });
  return 'CREATE TABLE IF NOT EXISTS ${quoteId(entity.tableName)} '
      '(${columns.join(', ')})';
}

String insertSql(EntityModel e, String onConflict) =>
    'INSERT OR $onConflict INTO ${quoteId(e.tableName)} '
    '(${e.fields.map((f) => quoteId(f.column)).join(', ')}) '
    'VALUES (${List.filled(e.fields.length, '?').join(', ')})';

String updateSql(EntityModel e, String onConflict) {
  var set = e.fields.where((f) => !f.isPrimaryKey).toList();
  if (set.isEmpty) set = [e.key];
  return 'UPDATE OR $onConflict ${quoteId(e.tableName)} SET '
      '${set.map((f) => '${quoteId(f.column)} = ?').join(', ')} '
      'WHERE ${quoteId(e.key.column)} = ?';
}

String deleteSql(EntityModel e) =>
    'DELETE FROM ${quoteId(e.tableName)} WHERE ${quoteId(e.key.column)} = ?';

String generateEntityMapper(EntityModel e) {
  final out =
      StringBuffer()..writeln(
        'List<Object?> _\$${e.className}Values(${e.className} item) => [',
      );
  for (final f in e.fields) {
    out.writeln('  ${encodeValue('item.${f.name}', f.type)},');
  }
  out
    ..writeln('];')
    ..writeln()
    ..writeln(
      '${e.className} _\$${e.className}FromRow(Map<String, Object?> row) =>',
    )
    ..writeln('    ${e.className}(');
  final byName = {for (final f in e.fields) f.name: f};
  String read(FieldModel f) =>
      decodeValue('row[${dartString(f.column)}]', f.type);
  for (final p in e.ctorParams) {
    final prefix = p.named ? '${p.field}: ' : '';
    out.writeln('      $prefix${read(byName[p.field]!)},');
  }
  out.write('    )');
  final inCtor = {for (final p in e.ctorParams) p.field};
  for (final f in e.fields.where((f) => !inCtor.contains(f.name))) {
    out.write('\n      ..${f.name} = ${read(f)}');
  }
  out.writeln(';');
  return out.toString();
}

String _writeBody(WriteMethod m) {
  final e = m.entity;
  final item = m.isList ? 'item' : m.paramName;
  final values = '_\$${e.className}Values($item)';
  final keyValue = encodeValue('$item.${e.key.name}', e.key.type);

  String call(String target) {
    switch (m.kind) {
      case WriteKind.insert:
        return '$target.rawInsert(${dartString(insertSql(e, m.onConflict))}, '
            '$values)';
      case WriteKind.update:
        // SET columns first, then the key for the WHERE clause.
        final args = <String>[];
        for (final f in e.fields) {
          if (!f.isPrimaryKey) {
            args.add(encodeValue('$item.${f.name}', f.type));
          }
        }
        if (args.isEmpty) args.add(keyValue);
        args.add(keyValue);
        return '$target.rawUpdate(${dartString(updateSql(e, m.onConflict))}, '
            '[${args.join(', ')}])';
      case WriteKind.delete:
        return '$target.rawDelete(${dartString(deleteSql(e))}, [$keyValue])';
    }
  }

  if (!m.isList) {
    return m.returns == WriteReturn.value
        ? '    return ${call('_db')};\n'
        : '    await ${call('_db')};\n';
  }
  final out = StringBuffer();
  final ret = m.returns == WriteReturn.nothing ? '' : 'return ';
  out.writeln('    ${ret}await _db.transaction((txn) async {');
  if (m.returns == WriteReturn.list) out.writeln('      final ids = <int>[];');
  if (m.returns == WriteReturn.value) out.writeln('      var count = 0;');
  out.writeln('      for (final item in ${m.paramName}) {');
  switch (m.returns) {
    case WriteReturn.nothing:
      out.writeln('        await ${call('txn')};');
    case WriteReturn.value:
      out.writeln('        count += await ${call('txn')};');
    case WriteReturn.list:
      out.writeln('        ids.add(await ${call('txn')});');
  }
  out.writeln('      }');
  if (m.returns == WriteReturn.list) out.writeln('      return ids;');
  if (m.returns == WriteReturn.value) out.writeln('      return count;');
  out.writeln('    });');
  return out.toString();
}

String _queryBody(QueryMethod m) {
  final query = parseQuery(m.sql);
  final byName = {for (final p in m.params) p.name: p};
  for (final name in query.params) {
    if (!byName.containsKey(name)) {
      throw MappingError('${m.name}: no method parameter for ":$name".');
    }
  }
  for (final p in m.params) {
    if (!query.params.contains(p.name)) {
      throw MappingError('${m.name}: parameter "${p.name}" is not in the SQL.');
    }
  }

  final sql = <String>[dartString(query.segments.first)];
  final args = <String>[];
  for (var i = 0; i < query.params.length; i++) {
    final p = byName[query.params[i]]!;
    if (p.isList) {
      sql.add("List.filled(${p.name}.length, '?').join(', ')");
      final each = encodeValue('e', p.type);
      args.add(each == 'e' ? '...${p.name}' : '...${p.name}.map((e) => $each)');
    } else {
      sql.add("'?'");
      args.add(encodeValue(p.name, p.type));
    }
    sql.add(dartString(query.segments[i + 1]));
  }
  // Merge neighbouring literals so only list parameters concatenate.
  final statement = sql.join(' + ').replaceAll("' + '", '');
  final call = '($statement, [${args.join(', ')}])';
  final verb = query.verb;

  final method = switch (verb) {
    'INSERT' || 'REPLACE' => 'rawInsert',
    'UPDATE' => 'rawUpdate',
    'DELETE' => 'rawDelete',
    _ => 'rawQuery',
  };
  final writes = method != 'rawQuery';

  if (m.result == ResultKind.nothing) {
    final run = writes ? method : 'execute';
    return '    await _db.$run$call;\n';
  }
  if (writes) {
    if (m.result != ResultKind.single || m.scalar?.kind != Kind.integer) {
      throw MappingError(
        '${m.name}: $verb must return Future<void> or Future<int?>.',
      );
    }
    return '    return _db.$method$call;\n';
  }

  final out = StringBuffer('    final rows = await _db.rawQuery$call;\n');
  final entity = m.entity;
  if (m.result == ResultKind.list) {
    final mapper =
        entity != null
            ? '_\$${entity.className}FromRow'
            : '(row) => ${decodeValue('row.values.first', m.scalar!)}';
    out.writeln('    return rows.map($mapper).toList();');
    return out.toString();
  }
  final nullable =
      entity != null
          ? m.signature.startsWith('Future<${entity.className}?>')
          : m.scalar!.nullable;
  final empty =
      nullable
          ? 'return null;'
          : 'throw StateError(${dartString('${m.name} returned no value')});';
  out.writeln('    if (rows.isEmpty) $empty');
  if (entity != null) {
    out.writeln('    return _\$${entity.className}FromRow(rows.first);');
  } else {
    out.writeln('    final value = rows.first.values.first;');
    out.writeln('    return ${decodeValue('value', m.scalar!)};');
  }
  return out.toString();
}

String generateDao(DaoModel dao) {
  final out =
      StringBuffer()
        ..writeln('class _\$${dao.className} extends ${dao.className} {')
        ..writeln('  _\$${dao.className}(this._db);')
        ..writeln()
        ..writeln('  final SqlDatabase _db;');
  for (final m in dao.methods) {
    out
      ..writeln()
      ..writeln('  @override')
      ..writeln('  ${m.signature} async {')
      ..write(switch (m) {
        QueryMethod() => _queryBody(m),
        WriteMethod() => _writeBody(m),
      })
      ..writeln('  }');
  }
  out.writeln('}');
  return out.toString();
}

String generateDatabase(DatabaseModel db) {
  final name = db.className;
  final snake =
      name
          .replaceAllMapped(RegExp(r'(?<=[a-z0-9])[A-Z]'), (m) => '_${m[0]}')
          .toLowerCase();
  final out = StringBuffer('''
// ignore_for_file: type=lint, unnecessary_non_null_assertion, unused_element

class \$${name}Builder {
  \$${name}Builder([this.name = '$snake.db']);

  final String name;
  final List<Migration> _migrations = [];

  \$${name}Builder addMigrations(List<Migration> migrations) {
    _migrations.addAll(migrations);
    return this;
  }

  Future<$name> build({
    bool encrypted = true,
    String? customPassword,
    KeyManager? keyManager,
  }) async {
    final db = _\$$name();
    db.database = await openEncryptedDatabase(
      name: name,
      version: ${db.version},
      migrations: _migrations,
      encrypted: encrypted,
      customPassword: customPassword,
      keyManager: keyManager,
      schema: const [
''');
  for (final e in db.entities) {
    out.writeln('        ${dartString(createTableSql(e))},');
  }
  out.write('''
      ],
    );
    return db;
  }
}

/// Floor-compatible entry point.
class \$Floor$name {
  static \$${name}Builder databaseBuilder(String name) =>
      \$${name}Builder(name);

  static \$${name}Builder inMemoryDatabaseBuilder() =>
      \$${name}Builder(':memory:');
}

class _\$$name extends $name {
''');
  db.daoGetters.forEach((getter, dao) {
    out
      ..writeln('  ${dao.className}? _$getter;')
      ..writeln()
      ..writeln('  @override')
      ..writeln(
        '  ${dao.className} get $getter => '
        '_$getter ??= _\$${dao.className}(database);',
      )
      ..writeln();
  });
  out.writeln('}');

  for (final e in db.entities) {
    out
      ..writeln()
      ..write(generateEntityMapper(e));
  }
  for (final dao
      in {for (final d in db.daoGetters.values) d.className: d}.values) {
    out
      ..writeln()
      ..write(generateDao(dao));
  }
  return out.toString();
}
