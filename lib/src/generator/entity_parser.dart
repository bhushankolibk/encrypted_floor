/// Reads annotated classes through the analyzer element model.
library;

import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/nullability_suffix.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:source_gen/source_gen.dart';

import 'dao_generator.dart';
import 'sql_mapper.dart';

const _base = 'package:encrypted_floor/src/annotations.dart';

const entityChecker = TypeChecker.fromUrl('$_base#Entity');
const primaryKeyChecker = TypeChecker.fromUrl('$_base#PrimaryKey');
const columnChecker = TypeChecker.fromUrl('$_base#ColumnInfo');
const ignoreChecker = TypeChecker.fromUrl('$_base#Ignore');
const convertersChecker = TypeChecker.fromUrl(
  'package:encrypted_floor/src/type_converter.dart#TypeConverters',
);

ConstantReader? readAnnotation(TypeChecker checker, Element element) {
  final value = checker.firstAnnotationOf(element, throwOnUnresolved: false);
  return value == null ? null : ConstantReader(value);
}

bool isNullable(DartType type) =>
    type.nullabilitySuffix == NullabilitySuffix.question;

String bareName(DartType type) {
  final text = type.getDisplayString(withNullability: true);
  return text.endsWith('?') ? text.substring(0, text.length - 1) : text;
}

Kind? builtInKind(DartType type) {
  if (type.isDartCoreInt) return Kind.integer;
  if (type.isDartCoreDouble) return Kind.real;
  if (type.isDartCoreString) return Kind.text;
  if (type.isDartCoreBool) return Kind.boolean;
  if (type.element?.name == 'Uint8List') return Kind.blob;
  if (type.element is EnumElement) return Kind.enumeration;
  return null;
}

/// Converters declared by @TypeConverters on [element].
List<ConverterModel> readConverters(Element element) {
  final annotation = readAnnotation(convertersChecker, element);
  if (annotation == null) return const [];
  return [
    for (final value in annotation.read('value').listValue)
      _converter(value.toTypeValue(), element),
  ];
}

ConverterModel _converter(DartType? type, Element source) {
  if (type is InterfaceType) {
    for (final parent in type.allSupertypes) {
      if (parent.element.name != 'TypeConverter') continue;
      final [t, s] = parent.typeArguments;
      final dbKind = builtInKind(s);
      if (dbKind == null || dbKind == Kind.enumeration) {
        throw InvalidGenerationSourceError(
          '${bareName(type)}: unsupported database type ${bareName(s)}.',
          element: source,
        );
      }
      return ConverterModel(
        className: bareName(type),
        dartType: bareName(t),
        dartNullable: isNullable(t),
        dbKind: dbKind,
        dbNullable: isNullable(s),
      );
    }
  }
  throw InvalidGenerationSourceError(
    '@TypeConverters entries must extend TypeConverter.',
    element: source,
  );
}

/// Maps [type] to a column. Earlier entries in [converters] win.
ValueType resolveType(
  DartType type,
  List<ConverterModel> converters,
  Element source,
) {
  final name = bareName(type);
  final nullable = isNullable(type);
  final matches = converters.where((c) => c.dartType == name).toList();
  if (matches.isNotEmpty) {
    final converter = matches.firstWhere(
      (c) => c.dartNullable == nullable,
      orElse: () => matches.first,
    );
    return ValueType(
      name,
      converter.dbKind,
      nullable: nullable,
      converter: converter,
    );
  }
  final kind = builtInKind(type);
  if (kind == null) {
    throw InvalidGenerationSourceError(
      'Unsupported type "$name". Register a TypeConverter for it.',
      element: source,
    );
  }
  return ValueType(name, kind, nullable: nullable);
}

EntityModel parseEntity(
  ClassElement element,
  List<ConverterModel> databaseConverters,
) {
  final annotation = readAnnotation(entityChecker, element);
  if (annotation == null) {
    throw InvalidGenerationSourceError(
      '${element.name} is listed in @Database but has no @Entity.',
      element: element,
    );
  }
  final className = element.name;
  final tableName = annotation.peek('tableName')?.stringValue ?? className;
  final entityConverters = readConverters(element);

  // Base class columns first, then this class.
  final classes = <InterfaceElement>[
    for (final parent in element.allSupertypes.reversed)
      if (!parent.isDartCoreObject) parent.element,
    element,
  ];
  final declared = <String, FieldElement>{};
  for (final owner in classes) {
    for (final field in owner.fields) {
      if (field.isStatic || field.isSynthetic) continue;
      declared[field.name] = field;
    }
  }

  final fields = <FieldModel>[];
  final byName = <String, FieldElement>{};
  for (final field in declared.values) {
    if (ignoreChecker.hasAnnotationOf(field, throwOnUnresolved: false)) {
      continue;
    }
    final name = field.name;
    if (name.startsWith('_')) {
      throw InvalidGenerationSourceError(
        '$className.$name: private fields need @ignore.',
        element: field,
      );
    }
    final key = readAnnotation(primaryKeyChecker, field);
    final column = readAnnotation(columnChecker, field);
    byName[name] = field;
    fields.add(
      FieldModel(
        name: name,
        column: column?.peek('name')?.stringValue ?? name,
        type: resolveType(field.type, [
          ...readConverters(field),
          ...entityConverters,
          ...databaseConverters,
        ], field),
        isPrimaryKey: key != null,
        autoGenerate: key?.read('autoGenerate').boolValue ?? false,
      ),
    );
  }

  final constructor = element.constructors.where((c) => c.name.isEmpty);
  if (constructor.isEmpty) {
    throw InvalidGenerationSourceError(
      '$className needs an unnamed constructor.',
      element: element,
    );
  }
  final params = <CtorParam>[];
  var skippedPositional = false;
  for (final param in constructor.first.parameters) {
    final name = param.name;
    if (!byName.containsKey(name)) {
      if (param.isRequired) {
        throw InvalidGenerationSourceError(
          '$className: required parameter "$name" matches no column.',
          element: element,
        );
      }
      if (!param.isNamed) skippedPositional = true;
      continue;
    }
    if (!param.isNamed && skippedPositional) {
      throw InvalidGenerationSourceError(
        '$className: put ignored positional parameters last.',
        element: element,
      );
    }
    params.add(CtorParam(name, named: param.isNamed));
  }
  final inConstructor = {for (final p in params) p.field};
  for (final entry in byName.entries) {
    final field = entry.value;
    if (!inConstructor.contains(entry.key) && field.isFinal && !field.isLate) {
      throw InvalidGenerationSourceError(
        '$className.${entry.key} is final but not a constructor parameter.',
        element: field,
      );
    }
  }

  return EntityModel(
    className: className,
    tableName: tableName,
    fields: fields,
    ctorParams: params,
  );
}
