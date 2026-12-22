import 'package:encrypted_floor/encrypted_floor.dart';

import 'note.dart';

@dao
abstract class NoteDao {
  @Query('SELECT * FROM notes ORDER BY pinned DESC, created_at DESC')
  Future<List<Note>> findAll();

  @Query('SELECT * FROM notes WHERE id = :id')
  Future<Note?> findById(int id);

  @Query('SELECT COUNT(*) FROM notes')
  Future<int?> count();

  @Query('DELETE FROM notes WHERE id IN (:ids)')
  Future<void> deleteByIds(List<int> ids);

  @Insert(onConflict: OnConflictStrategy.replace)
  Future<int> insertNote(Note note);

  @insert
  Future<List<int>> insertNotes(List<Note> notes);

  @update
  Future<int> updateNote(Note note);

  @delete
  Future<void> deleteNote(Note note);
}
