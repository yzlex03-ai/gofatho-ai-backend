import 'dart:io';
import 'dart:typed_data';
import 'package:sqflite/sqflite.dart';

/// Which data the app carries: the first seven hex digits of the SHA-256 of
/// assets/gofatho_ai_master.sqlite. It has to change whenever that file does, or
/// people who already have the app keep the old data. backend/test_data_labels.py
/// fails until it matches, and names the right value.
const int bundledDataVersion = 0x183b8af;

const String _suggestions = 'translation_feedback';

/// Opens the database at [path], first putting the app's own data there when it
/// is missing or not [version].
///
/// The suggestions the user wrote are kept. The new file is finished under
/// another name and only then takes the old one's place, so an update that is cut
/// off, or finds no room, leaves the old data working and is tried again later.
Future<Database> openBundledDatabase({
  required String path,
  required int version,
  required Future<Uint8List> Function() loadBundled,
}) async {
  if (!await File(path).exists()) {
    await File(path).parent.create(recursive: true);
    return _install(path, version, loadBundled, const []);
  }

  var written = const <Map<String, Object?>>[];
  var readable = true;
  final old = await openDatabase(path);
  try {
    final installed = Sqflite.firstIntValue(await old.rawQuery('PRAGMA user_version'));
    if (installed == version) return old;
    // The same rule as TranslationFeedback.isSample.
    written = await old.query(_suggestions, where: 'NOT (id <= 8 AND synced_to_cloud = 1)', orderBy: 'id');
  } on DatabaseException catch (e) {
    // An app closed during its very first start could leave half a file behind.
    // It holds nothing the user wrote. Any other error is not a reason to replace it.
    readable = false;
    if (!_isDamaged(e)) {
      await old.close();
      rethrow;
    }
  }
  await old.close();

  try {
    return await _install(path, version, loadBundled, written);
  } catch (_) {
    await _deleteFiles(_unfinished(path));
    if (!readable) rethrow;
    return openDatabase(path);
  }
}

String _unfinished(String path) => '$path.new';

bool _isDamaged(DatabaseException e) {
  final text = e.toString();
  return e.isNoSuchTableError() || text.contains('malformed') || text.contains('not a database');
}

Future<Database> _install(
  String path,
  int version,
  Future<Uint8List> Function() loadBundled,
  List<Map<String, Object?>> written,
) async {
  final unfinished = _unfinished(path);
  await _deleteFiles(unfinished);
  await File(unfinished).writeAsBytes(await loadBundled(), flush: true);

  final db = await openDatabase(unfinished);
  try {
    if (written.isNotEmpty) {
      final columns = {
        for (final c in await db.rawQuery('PRAGMA table_info($_suggestions)')) c['name'] as String,
      };
      await db.transaction((txn) async {
        for (final row in written) {
          // A new id, so it never collides with a sample that ships with the data.
          await txn.insert(_suggestions, {
            for (final cell in row.entries)
              if (cell.key != 'id' && columns.contains(cell.key)) cell.key: cell.value,
          });
        }
      });
    }
    await db.execute('PRAGMA user_version = $version');
  } finally {
    await db.close();
  }

  // Left-over journals belong to the old file and must not be applied to the new one.
  await _deleteFiles(path, keepDatabase: true);
  await File(unfinished).rename(path);
  return openDatabase(path);
}

Future<void> _deleteFiles(String path, {bool keepDatabase = false}) async {
  for (final end in [if (!keepDatabase) '', '-journal', '-wal', '-shm']) {
    final file = File('$path$end');
    if (await file.exists()) await file.delete();
  }
}
