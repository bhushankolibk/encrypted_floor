import 'package:encrypted_floor/encrypted_floor.dart';

class DateTimeConverter extends TypeConverter<DateTime, int> {
  @override
  DateTime decode(int databaseValue) =>
      DateTime.fromMillisecondsSinceEpoch(databaseValue);

  @override
  int encode(DateTime value) => value.millisecondsSinceEpoch;
}

@Entity(tableName: 'notes')
class Note {
  Note({
    this.id,
    required this.title,
    required this.createdAt,
    this.body,
    this.pinned = false,
  });

  @PrimaryKey(autoGenerate: true)
  final int? id;

  final String title;
  final String? body;
  final bool pinned;

  @ColumnInfo(name: 'created_at')
  final DateTime createdAt;
}
