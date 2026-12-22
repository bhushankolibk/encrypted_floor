/// Pure Dart: SQL text and value mapping. No analyzer imports.
library;

/// A generator input problem, reported to the user by build_runner.
class MappingError implements Exception {
  const MappingError(this.message);

  final String message;

  @override
  String toString() => message;
}

enum Kind { integer, real, text, blob, boolean, enumeration }

const _sqlTypes = {
  Kind.integer: 'INTEGER',
  Kind.real: 'REAL',
  Kind.text: 'TEXT',
  Kind.blob: 'BLOB',
  Kind.boolean: 'INTEGER',
  Kind.enumeration: 'INTEGER',
};

const _dartTypes = {
  Kind.integer: 'int',
  Kind.real: 'double',
  Kind.text: 'String',
  Kind.blob: 'Uint8List',
  Kind.boolean: 'bool',
};

class ConverterModel {
  const ConverterModel({
    required this.className,
    required this.dartType,
    required this.dbKind,
    this.dartNullable = false,
    this.dbNullable = false,
  });

  final String className;

  /// T without the trailing `?`.
  final String dartType;
  final bool dartNullable;
  final Kind dbKind;
  final bool dbNullable;
}

class ValueType {
  const ValueType(
    this.dartType,
    this.kind, {
    this.nullable = false,
    this.converter,
  });

  /// Dart type without the trailing `?`.
  final String dartType;

  /// Ignored when [converter] is set.
  final Kind kind;
  final bool nullable;
  final ConverterModel? converter;

  String get sqlType => _sqlTypes[converter?.dbKind ?? kind]!;

  ValueType get nonNull => ValueType(dartType, kind, converter: converter);
}

String quoteId(String name) => '`${name.replaceAll('`', '``')}`';

/// A single-quoted Dart string literal for [value].
String dartString(String value) {
  final escaped = value
      .replaceAll(r'\', r'\\')
      .replaceAll("'", r"\'")
      .replaceAll(r'$', r'\$')
      .replaceAll('\r', r'\r')
      .replaceAll('\n', r'\n');
  return "'$escaped'";
}

/// Dart expression turning [expr] into a value SQLite can store.
String encodeValue(String expr, ValueType type) {
  final c = type.converter;
  if (c != null) {
    var call = '${c.className}().encode($expr)';
    if (type.nullable && !c.dartNullable) {
      call = '$expr == null ? null : ${c.className}().encode($expr!)';
    }
    if (c.dbKind != Kind.boolean) return call;
    return encodeValue(
      '($call)',
      ValueType('bool', Kind.boolean, nullable: c.dbNullable || type.nullable),
    );
  }
  switch (type.kind) {
    case Kind.boolean:
      return type.nullable
          ? '($expr == null ? null : ($expr! ? 1 : 0))'
          : '($expr ? 1 : 0)';
    case Kind.enumeration:
      return type.nullable ? '$expr?.index' : '$expr.index';
    case Kind.integer:
    case Kind.real:
    case Kind.text:
    case Kind.blob:
      return expr;
  }
}

/// Dart expression turning the stored value [expr] back into [type].
String decodeValue(String expr, ValueType type) {
  final c = type.converter;
  if (c != null) {
    final db = ValueType(
      _dartTypes[c.dbKind]!,
      c.dbKind,
      nullable: c.dbNullable,
    );
    var call = '${c.className}().decode(${decodeValue(expr, db)})';
    if (type.nullable && !c.dbNullable) {
      return '$expr == null ? null : $call';
    }
    if (!type.nullable && c.dartNullable) call = '$call!';
    return call;
  }
  final n = type.nullable;
  switch (type.kind) {
    case Kind.integer:
    case Kind.text:
    case Kind.blob:
      return '$expr as ${type.dartType}${n ? '?' : ''}';
    case Kind.real:
      return n ? '($expr as num?)?.toDouble()' : '($expr as num).toDouble()';
    case Kind.boolean:
      final read = '($expr as int) != 0';
      return n ? '$expr == null ? null : $read' : read;
    case Kind.enumeration:
      final read = '${type.dartType}.values[$expr as int]';
      return n ? '$expr == null ? null : $read' : read;
  }
}

/// SQL split around its parameters: `segments.length == params.length + 1`.
class ParsedQuery {
  const ParsedQuery(this.segments, this.params);

  final List<String> segments;
  final List<String> params;

  /// The first keyword, upper case.
  String get verb {
    final sql = segments.first.replaceAll(
      RegExp(r'--[^\n]*|/\*.*?\*/', dotAll: true),
      ' ',
    );
    return RegExp(r'[A-Za-z]+').firstMatch(sql)?.group(0)?.toUpperCase() ?? '';
  }
}

/// Finds `:name` placeholders outside literals, identifiers and comments.
ParsedQuery parseQuery(String sql) {
  // Alternatives are tried in order, so quoted text and comments are consumed
  // before a ':' inside them can be seen.
  final token = RegExp(
    r"""'(?:[^']|'')*'|"(?:[^"]|"")*"|`(?:[^`]|``)*`|\[[^\]]*\]|--[^\n]*|/\*[\s\S]*?\*/|:([A-Za-z_]\w*)|\?""",
  );
  final segments = <String>[];
  final params = <String>[];
  var last = 0;
  for (final match in token.allMatches(sql)) {
    if (match.group(0) == '?') {
      throw MappingError('Use :name parameters instead of "?" in: $sql');
    }
    final name = match.group(1);
    if (name == null) continue;
    segments.add(sql.substring(last, match.start));
    params.add(name);
    last = match.end;
  }
  segments.add(sql.substring(last));
  return ParsedQuery(segments, params);
}
