import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:build/build.dart';
import 'package:source_gen/source_gen.dart';

import '../annotations.dart';
import 'dao_generator.dart';
import 'entity_parser.dart';
import 'sql_mapper.dart';

const _base = 'package:encrypted_floor/src/annotations.dart';
const _daoChecker = TypeChecker.fromUrl('$_base#Dao');
const _queryChecker = TypeChecker.fromUrl('$_base#Query');
const _insertChecker = TypeChecker.fromUrl('$_base#Insert');
const _updateChecker = TypeChecker.fromUrl('$_base#Update');
const _deleteChecker = TypeChecker.fromUrl('$_base#Delete');

/// Generates everything for a class annotated with @Database.
class EncryptedFloorGenerator extends GeneratorForAnnotation<Database> {
  @override
  String generateForAnnotatedElement(
    Element element,
    ConstantReader annotation,
    BuildStep buildStep,
  ) {
    if (element is! ClassElement || !element.isAbstract) {
      throw InvalidGenerationSourceError(
        '@Database must be on an abstract class.',
        element: element,
      );
    }
    try {
      return generateDatabase(_parseDatabase(element, annotation));
    } on MappingError catch (error) {
      throw InvalidGenerationSourceError(error.message, element: element);
    }
  }

  DatabaseModel _parseDatabase(
    ClassElement element,
    ConstantReader annotation,
  ) {
    final version = annotation.read('version').intValue;
    if (version < 1) {
      throw const MappingError('Database version must be 1 or higher.');
    }
    final converters = readConverters(element);
    final entities = <EntityModel>[];
    for (final value in annotation.read('entities').listValue) {
      final type = value.toTypeValue();
      final entity = type?.element;
      if (entity is! ClassElement) {
        throw const MappingError('@Database entities must be classes.');
      }
      entities.add(parseEntity(entity, converters));
    }

    final daos = <String, DaoModel>{};
    for (final getter in element.accessors) {
      if (!getter.isGetter || !getter.isAbstract) continue;
      final dao = getter.returnType.element;
      if (dao is! ClassElement ||
          !_daoChecker.hasAnnotationOf(dao, throwOnUnresolved: false)) {
        throw InvalidGenerationSourceError(
          'Abstract getter "${getter.name}" must return a @dao class.',
          element: getter,
        );
      }
      daos[getter.name] = _parseDao(dao, entities, converters);
    }

    return DatabaseModel(
      className: element.name,
      version: version,
      entities: entities,
      daoGetters: daos,
    );
  }

  DaoModel _parseDao(
    ClassElement dao,
    List<EntityModel> entities,
    List<ConverterModel> databaseConverters,
  ) {
    final daoConverters = readConverters(dao);
    final methods = <String, DaoMethod>{};
    final seen = <String>{};
    // thisType first so overrides win. InterfaceType.methods substitutes
    // generics, which makes a shared BaseDao<T> work.
    for (final type in [dao.thisType, ...dao.allSupertypes]) {
      if (type.isDartCoreObject) continue;
      for (final method in type.methods) {
        if (method.isStatic || !seen.add(method.name)) continue;
        if (!method.declaration.isAbstract) continue;
        methods[method.name] = _parseMethod(method, entities, [
          ...readConverters(method.declaration),
          ...daoConverters,
          ...databaseConverters,
        ]);
      }
    }
    return DaoModel(dao.name, methods.values.toList());
  }

  DaoMethod _parseMethod(
    MethodElement method,
    List<EntityModel> entities,
    List<ConverterModel> converters,
  ) {
    final source = method.declaration;
    Never fail(String message) =>
        throw InvalidGenerationSourceError(
          '${method.name}: $message',
          element: source,
        );

    final returnType = method.returnType;
    if (returnType is! InterfaceType || !returnType.isDartAsyncFuture) {
      fail('must return a Future. Stream queries are not supported.');
    }
    final inner = returnType.typeArguments.single;
    final signature = _signature(method);

    EntityModel? entityFor(DartType type) {
      for (final e in entities) {
        if (e.className == bareName(type)) return e;
      }
      return null;
    }

    final query = readAnnotation(_queryChecker, source);
    if (query != null) {
      final params = [
        for (final p in method.parameters)
          if (p.type case final InterfaceType t when t.isDartCoreList)
            ParamModel(
              p.name,
              resolveType(t.typeArguments.single, converters, source),
              isList: true,
            )
          else
            ParamModel(p.name, resolveType(p.type, converters, source)),
      ];
      var result = ResultKind.single;
      var item = inner;
      if (inner is VoidType) {
        result = ResultKind.nothing;
      } else if (inner is InterfaceType && inner.isDartCoreList) {
        result = ResultKind.list;
        item = inner.typeArguments.single;
      }
      final entity = result == ResultKind.nothing ? null : entityFor(item);
      return QueryMethod(
        method.name,
        signature,
        sql: query.read('value').stringValue,
        params: params,
        result: result,
        entity: entity,
        scalar:
            result == ResultKind.nothing || entity != null
                ? null
                : resolveType(item, converters, source),
      );
    }

    final insert = readAnnotation(_insertChecker, source);
    final update = readAnnotation(_updateChecker, source);
    final delete = readAnnotation(_deleteChecker, source);
    final kind =
        insert != null
            ? WriteKind.insert
            : update != null
            ? WriteKind.update
            : delete != null
            ? WriteKind.delete
            : fail('abstract DAO methods need a supported annotation.');

    if (method.parameters.length != 1) {
      fail('expects exactly one parameter.');
    }
    final param = method.parameters.single;
    var type = param.type;
    var isList = false;
    if (type case final InterfaceType t when t.isDartCoreList) {
      type = t.typeArguments.single;
      isList = true;
    }
    final entity = entityFor(type);
    if (entity == null || isNullable(type)) {
      fail('parameter must be an entity of this database, or a List of them.');
    }

    final WriteReturn returns;
    if (inner is VoidType) {
      returns = WriteReturn.nothing;
    } else if (inner.isDartCoreInt && !(isList && kind == WriteKind.insert)) {
      returns = WriteReturn.value;
    } else if (kind == WriteKind.insert &&
        isList &&
        inner is InterfaceType &&
        inner.isDartCoreList &&
        inner.typeArguments.single.isDartCoreInt) {
      returns = WriteReturn.list;
    } else {
      fail('unsupported return type ${returnType.getDisplayString(withNullability: true)}.');
    }

    final strategy =
        (insert ?? update)
            ?.read('onConflict')
            .objectValue
            .getField('index')
            ?.toIntValue();
    return WriteMethod(
      method.name,
      signature,
      kind: kind,
      entity: entity,
      paramName: param.name,
      isList: isList,
      returns: returns,
      onConflict:
          strategy == null
              ? 'ABORT'
              : OnConflictStrategy.values[strategy].name.toUpperCase(),
    );
  }

  String _signature(MethodElement method) {
    final required = <String>[];
    final optional = <String>[];
    final named = <String>[];
    for (final p in method.parameters) {
      final text = '${p.type.getDisplayString(withNullability: true)} ${p.name}';
      final value =
          p.defaultValueCode == null ? '' : ' = ${p.defaultValueCode}';
      if (p.isNamed) {
        named.add('${p.isRequiredNamed ? 'required ' : ''}$text$value');
      } else if (p.isOptionalPositional) {
        optional.add('$text$value');
      } else {
        required.add(text);
      }
    }
    final all = [
      ...required,
      if (optional.isNotEmpty) '[${optional.join(', ')}]',
      if (named.isNotEmpty) '{${named.join(', ')}}',
    ];
    return '${method.returnType.getDisplayString(withNullability: true)} ${method.name}'
        '(${all.join(', ')})';
  }
}
