import 'package:encrypted_floor/encrypted_floor.dart';

import 'note.dart';
import 'note_dao.dart';

part 'app_database.g.dart';

@TypeConverters([DateTimeConverter])
@Database(version: 1, entities: [Note])
abstract class AppDatabase extends EncryptedFloorDatabase {
  NoteDao get noteDao;
}
