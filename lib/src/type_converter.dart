/// Converts between a Dart value [T] and a database value [S].
///
/// [S] must be int, double, String, bool or Uint8List, optionally nullable.
/// Converters need an unnamed constructor with no required arguments.
abstract class TypeConverter<T, S> {
  T decode(S databaseValue);

  S encode(T value);
}

/// Registers converters on a database, DAO, entity, field or query method.
class TypeConverters {
  const TypeConverters(this.value);

  final List<Type> value;
}
