import 'package:flutter/material.dart';

import 'app_database.dart';
import 'note.dart';
import 'note_dao.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final database = await $AppDatabaseBuilder('notes.db').build();
  runApp(NotesApp(dao: database.noteDao));
}

class NotesApp extends StatelessWidget {
  const NotesApp({super.key, required this.dao});

  final NoteDao dao;

  @override
  Widget build(BuildContext context) => MaterialApp(home: NotesPage(dao: dao));
}

class NotesPage extends StatefulWidget {
  const NotesPage({super.key, required this.dao});

  final NoteDao dao;

  @override
  State<NotesPage> createState() => _NotesPageState();
}

class _NotesPageState extends State<NotesPage> {
  late Future<List<Note>> _notes = widget.dao.findAll();

  void _reload() {
    if (!mounted) return;
    setState(() {
      _notes = widget.dao.findAll();
    });
  }

  Future<void> _add() async {
    final now = DateTime.now();
    await widget.dao.insertNote(
      Note(title: 'Note at ${now.hour}:${now.minute}', createdAt: now),
    );
    _reload();
  }

  Future<void> _delete(Note note) async {
    await widget.dao.deleteNote(note);
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Encrypted notes')),
      body: FutureBuilder<List<Note>>(
        future: _notes,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(child: Text('${snapshot.error}'));
          }
          final notes = snapshot.data ?? const <Note>[];
          return ListView(
            children: [
              for (final note in notes)
                ListTile(
                  title: Text(note.title),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete),
                    onPressed: () => _delete(note),
                  ),
                ),
            ],
          );
        },
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: _add,
        child: const Icon(Icons.add),
      ),
    );
  }
}
