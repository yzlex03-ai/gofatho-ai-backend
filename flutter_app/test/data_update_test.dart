import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gofatho_ai/services/api_sync_service.dart';
import 'package:gofatho_ai/services/bundled_database.dart';
import 'package:gofatho_ai/services/database_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory dir;
  late String path;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('gofatho_data');
    path = '${dir.path}/app/data.sqlite';
  });
  tearDown(() => dir.delete(recursive: true));

  var made = 0;

  /// A small database like the bundled one: one word and eight samples.
  Future<Uint8List> bundle(String word, {bool withStatus = true}) async {
    final file = '${dir.path}/bundle${made++}.sqlite';
    final db = await openDatabase(file);
    await db.execute('CREATE TABLE dictionary (id INTEGER PRIMARY KEY, headword TEXT)');
    await db.insert('dictionary', {'headword': word});
    await db.execute('CREATE TABLE translation_feedback (id INTEGER PRIMARY KEY AUTOINCREMENT, '
        'suggested_correction TEXT, ${withStatus ? 'status TEXT, ' : ''}synced_to_cloud INTEGER)');
    for (var i = 1; i <= 8; i++) {
      await db.insert('translation_feedback', {'suggested_correction': '$word sample $i', 'synced_to_cloud': 1});
    }
    await db.close();
    return File(file).readAsBytes();
  }

  Future<Database> open(int version, Future<Uint8List> Function() load) =>
      openBundledDatabase(path: path, version: version, loadBundled: load);
  Future<String> word(Database db) async => (await db.query('dictionary')).single['headword'] as String;
  Future<List<Object?>> suggestions(Database db) async =>
      [for (final r in await db.query('translation_feedback', orderBy: 'id')) r['suggested_correction']];
  Future<Uint8List> notNeeded() async => fail('the bundled data was loaded without need');

  /// The app as it was before data had a version, with two suggestions in it.
  Future<void> oldInstall() async {
    await File(path).parent.create(recursive: true);
    await File(path).writeAsBytes(await bundle('old'));
    final db = await openDatabase(path);
    await db.insert('translation_feedback', {'suggested_correction': 'mine', 'status': 'Queued Offline', 'synced_to_cloud': 0});
    await db.insert('translation_feedback', {'suggested_correction': 'mine, sent', 'status': 'Sent', 'synced_to_cloud': 1});
    await db.close();
  }

  test('the first start copies the data, and later starts leave it alone', () async {
    var db = await open(1, () => bundle('new'));
    expect(await word(db), 'new');
    await db.close();
    db = await open(1, notNeeded);
    expect(await suggestions(db), hasLength(8));
    await db.close();
  });

  test('an update brings the new data and keeps what the user wrote', () async {
    await oldInstall();
    final db = await open(2, () => bundle('new'));
    expect(await word(db), 'new');
    final rows = await db.query('translation_feedback', where: 'id > 8', orderBy: 'id');
    expect(rows.map((r) => [r['suggested_correction'], r['status'], r['synced_to_cloud']]), [
      ['mine', 'Queued Offline', 0],
      ['mine, sent', 'Sent', 1],
    ]);
    expect((await suggestions(db)).take(8), everyElement(startsWith('new sample')));
    await db.close();

    // The next update keeps them once, not twice.
    final next = await open(3, () => bundle('newer', withStatus: false));
    expect(await word(next), 'newer');
    expect((await suggestions(next)).skip(8), ['mine', 'mine, sent']);
    await next.close();
    expect(Directory('${dir.path}/app').listSync(), hasLength(1));
  });

  test('an update that fails leaves the old data working, and is tried again', () async {
    await oldInstall();
    final half = Uint8List.sublistView(await bundle('new'), 0, 3000);
    for (final load in <Future<Uint8List> Function()>[() async => throw const FileSystemException('no room'), () async => half]) {
      final db = await open(2, load);
      expect(await word(db), 'old');
      expect((await suggestions(db)).skip(8), ['mine', 'mine, sent']);
      await db.close();
    }
    final db = await open(2, () => bundle('new'));
    expect(await word(db), 'new');
    expect((await suggestions(db)).skip(8), ['mine', 'mine, sent']);
    await db.close();
  });

  test('half a file from a first start that was cut off is replaced', () async {
    final whole = await bundle('new');
    await File(path).parent.create(recursive: true);
    for (final broken in [Uint8List(0), Uint8List.sublistView(whole, 0, 3000), Uint8List.fromList(utf8.encode('x' * 5000))]) {
      await File(path).writeAsBytes(broken);
      final db = await open(1, () async => whole);
      expect(await word(db), 'new');
      await db.close();
    }
  });

  test('with the real data: each suggestion is sent once, and waits when it could not go', () async {
    await databaseFactory.setDatabasesPath(dir.path);
    final db = GofathoDatabaseService.instance;
    final both = await Future.wait([db.database, db.database]);
    expect(identical(both[0], both[1]), isTrue);
    expect((await db.searchDictionary(query: 'lo77o')), isNotEmpty);
    Future<void> suggest(String text) => db.insertFeedbackOffline(
          sourceText: 'x', sourceLang: 'eng_Latn', targetLang: 'gof_Latn', initialAiOutput: '',
          suggestedCorrection: text, fidelScript: '', woredaDialect: 'Sawula Town',
          contributorRole: 'App user', domainCategory: 'Mobile Translator', linguisticNote: '');
    await suggest('one');
    await suggest('two');
    await suggest('refused');

    final seen = <String>[];
    Future<FeedbackSendResult> send(int Function(String) answer) => http.runWithClient(
          () => GofathoApiSyncService.instance.sendPendingFeedback(),
          () => MockClient((request) async {
            final text = (jsonDecode(request.body) as Map)['suggested_gofatho_latin'] as String;
            seen.add(text);
            return http.Response('{}', answer(text));
          }),
        );

    var result = await send((_) => 503);
    expect(seen, hasLength(1), reason: 'a server problem stops the sending');
    expect(result.message, '3 still to send. The server has a problem right now.');

    seen.clear();
    result = await send((text) => text == 'refused' ? 422 : 200);
    expect(seen.toSet(), {'one', 'two', 'refused'});
    expect(result.message, startsWith('Sent 2 suggestions. 1 still to send. '));

    seen.clear();
    result = await send((_) => 200);
    expect(seen, ['refused'], reason: 'what the server has is not sent again');
    expect(result.message, 'Sent 1 suggestion.');
    result = await send((_) => 200);
    expect(result.message, 'Nothing new to send.');
    expect((await db.getFeedbackList()).where((f) => f.isSample), hasLength(8));
    await (await db.database).close();
  });
}
