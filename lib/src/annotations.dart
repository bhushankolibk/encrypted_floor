/// Marks the database class.
class Database {
  const Database({required this.version, required this.entities});

  final int version;
  final List<Type> entities;
}

/// Marks a class stored in a table. The table name defaults to the class name.
class Entity {
  const Entity({this.tableName});

  final String? tableName;
}

const entity = Entity();

/// Marks the primary key field. Exactly one is required per entity.
class PrimaryKey {
  const PrimaryKey({this.autoGenerate = false});

  final bool autoGenerate;
}

const primaryKey = PrimaryKey();

/// Overrides the column name of a field.
class ColumnInfo {
  const ColumnInfo({this.name});

  final String? name;
}

/// Excludes a field from the table.
class Ignore {
  const Ignore();
}

const ignore = Ignore();

/// Marks a data access object.
class Dao {
  const Dao();
}

const dao = Dao();

/// Runs [value], binding `:name` placeholders to method parameters.
class Query {
  const Query(this.value);

  final String value;
}

/// What SQLite does when a constraint is violated.
enum OnConflictStrategy { replace, rollback, abort, fail, ignore }

/// Same values as sqflite's ConflictAlgorithm.
typedef ConflictAlgorithm = OnConflictStrategy;

class Insert {
  const Insert({this.onConflict = OnConflictStrategy.abort});

  final OnConflictStrategy onConflict;
}

const insert = Insert();

class Update {
  const Update({this.onConflict = OnConflictStrategy.abort});

  final OnConflictStrategy onConflict;
}

const update = Update();

class Delete {
  const Delete();
}

const delete = Delete();
