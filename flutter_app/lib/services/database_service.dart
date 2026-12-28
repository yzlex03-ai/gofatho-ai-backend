import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import '../models/gofatho_models.dart';
import 'bundled_database.dart';

/// Reads the SQLite database bundled with the app: dictionary, phrasebook,
/// textbook exercises, New Testament, grammar tables and the user's own suggestions.
/// Searches are plain LIKE queries (the FTS5 tables are used by the server only).
class GofathoDatabaseService {
  static final GofathoDatabaseService instance = GofathoDatabaseService._internal();
  GofathoDatabaseService._internal();

  Future<Database>? _db;

  /// The open database. Everyone who asks while it is being opened waits for the
  /// same one, so that an update of the data never runs twice at once.
  Future<Database> get database => _db ??= _open().onError((Object error, StackTrace stack) {
        _db = null;
        Error.throwWithStackTrace(error, stack);
      });

  Future<Database> _open() async => openBundledDatabase(
        path: p.join(await getDatabasesPath(), 'gofatho_ai_master.sqlite'),
        version: bundledDataVersion,
        loadBundled: () async {
          final data = await rootBundle.load('assets/gofatho_ai_master.sqlite');
          return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
        },
      );

  /// Strips common Gofatho nominal & verbal suffixes to uncover candidate roots for On-Device RAG
  static String stripGofathoSuffixes(String word) {
    var stem = word.toLowerCase().replaceAll('ʔ', '7').trim();
    const suffixes = [
      'idosona', 'oosona', 'ibeenna', 'abeenna', 'ideta', 'tetha', 'tethi',
      'tappe', 'anaw', 'anau', 'ikko', 'ishin', 'ishe', 'awsu', 'aasa',
      'oppa', 'ofite', 'ana', 'idi', 'ada', 'asu', 'ays', 'ais', 'oos',
      'ees', 'ppe', 'ite', 'is', 'ti', 'ta', 'ra',
    ];
    for (final suf in suffixes) {
      if (stem.length > suf.length + 2 && stem.endsWith(suf)) {
        return stem.substring(0, stem.length - suf.length);
      }
    }
    return stem;
  }

  /// Finds dictionary entries, phrases and textbook exercises that match any word of the query.
  Future<Map<String, dynamic>> retrieveLocalRagBundle(String queryText) async {
    final db = await database;
    final cleanQ = queryText.trim();
    final rawTokens = cleanQ
        .split(RegExp(r'[^A-Za-z7\u1200-\u137F\uAB00-\uAB2F]+'))
        .where((t) => t.length >= 2)
        .toList();

    final searchTerms = <String>{};
    for (final tok in rawTokens) {
      searchTerms.add(tok.toLowerCase());
      final root = stripGofathoSuffixes(tok);
      if (root.length >= 2) searchTerms.add(root);
    }

    final dictHits = <DictionaryEntry>[];
    final seenDictIds = <int>{};
    for (final term in searchTerms.take(8)) {
      final rows = await db.query(
        'dictionary',
        where: 'lower(headword) = ? OR lower(normalized_form) = ? OR lower(english) LIKE ? OR amharic LIKE ? OR lower(headword) LIKE ?',
        whereArgs: [term, term, '%$term%', '%$term%', '$term%'],
        limit: 4,
      );
      for (final r in rows) {
        final entry = DictionaryEntry.fromMap(r);
        if (!seenDictIds.contains(entry.id)) {
          seenDictIds.add(entry.id);
          dictHits.add(entry);
        }
      }
      if (dictHits.length >= 8) break;
    }

    final phraseHits = <EverydayPhrase>[];
    final seenPhraseIds = <int>{};
    for (final term in [cleanQ, ...searchTerms.take(5)]) {
      if (term.isEmpty) continue;
      final rows = await db.query(
        'everyday_phrasebook',
        where: 'gofatho_latin LIKE ? OR english LIKE ? OR amharic LIKE ?',
        whereArgs: ['%$term%', '%$term%', '%$term%'],
        limit: 4,
      );
      for (final r in rows) {
        final ph = EverydayPhrase.fromMap(r);
        if (!seenPhraseIds.contains(ph.id)) {
          seenPhraseIds.add(ph.id);
          phraseHits.add(ph);
        }
      }
      if (phraseHits.length >= 6) break;
    }

    final meezeHits = <MeezeExercise>[];
    final seenMeezeIds = <int>{};
    for (final term in [cleanQ, ...searchTerms.take(5)]) {
      if (term.isEmpty) continue;
      final rows = await db.query(
        'curriculum_meeze_exercises',
        where: 'gofatho_prompt_latin LIKE ? OR english_translation LIKE ? OR amharic_translation LIKE ? OR chapter_title_gofatho LIKE ?',
        whereArgs: ['%$term%', '%$term%', '%$term%', '%$term%'],
        limit: 3,
      );
      for (final r in rows) {
        final mz = MeezeExercise.fromMap(r);
        if (!seenMeezeIds.contains(mz.id)) {
          seenMeezeIds.add(mz.id);
          meezeHits.add(mz);
        }
      }
      if (meezeHits.length >= 5) break;
    }

    return {
      'dictionary': dictHits,
      'phrases': phraseHits,
      'meeze': meezeHits,
    };
  }

  /// Searches the dictionary.
  Future<List<DictionaryEntry>> searchDictionary({String query = '', String domain = '', int limit = 80}) async {
    final db = await database;
    final q = query.trim();
    List<Map<String, dynamic>> rows;
    if (q.isEmpty && domain.isEmpty) {
      rows = await db.query('dictionary', orderBy: 'normalized_form ASC', limit: limit);
    } else if (q.isEmpty && domain.isNotEmpty) {
      rows = await db.query(
        'dictionary',
        where: 'domain LIKE ?',
        whereArgs: ['%$domain%'],
        orderBy: 'normalized_form ASC',
        limit: limit,
      );
    } else {
      final likeQ = '%$q%';
      rows = await db.query(
        'dictionary',
        where: 'headword LIKE ? OR english LIKE ? OR amharic LIKE ?',
        whereArgs: [likeQ, likeQ, likeQ],
        orderBy: 'normalized_form ASC',
        limit: limit,
      );
    }
    return rows.map((r) => DictionaryEntry.fromMap(r)).toList();
  }

  /// Searches the phrasebook.
  Future<List<EverydayPhrase>> searchPhrasebook({String query = '', String domain = '', int limit = 100}) async {
    final db = await database;
    final q = query.trim();
    List<Map<String, dynamic>> rows;
    if (q.isEmpty && domain.isEmpty) {
      rows = await db.query('everyday_phrasebook', orderBy: 'id ASC', limit: limit);
    } else if (q.isEmpty && domain.isNotEmpty) {
      rows = await db.query(
        'everyday_phrasebook',
        where: 'domain LIKE ?',
        whereArgs: ['%$domain%'],
        orderBy: 'id ASC',
        limit: limit,
      );
    } else {
      final likeQ = '%$q%';
      rows = await db.query(
        'everyday_phrasebook',
        where: 'gofatho_latin LIKE ? OR gofatho_fidel LIKE ? OR amharic LIKE ? OR english LIKE ?',
        whereArgs: [likeQ, likeQ, likeQ, likeQ],
        orderBy: 'id ASC',
        limit: limit,
      );
    }
    return rows.map((r) => EverydayPhrase.fromMap(r)).toList();
  }

  /// Finds the phrase that says exactly [text], ignoring case and end punctuation.
  Future<EverydayPhrase?> findExactPhrase(String text, String sourceLang) async {
    const endMarks = ' .?!።፧';
    final column = switch (sourceLang) {
      'gof_Latn' => 'gofatho_latin',
      'gof_Ethi' => 'gofatho_fidel',
      'amh_Ethi' => 'amharic',
      _ => 'english',
    };
    final db = await database;
    final rows = await db.query(
      'everyday_phrasebook',
      where: "rtrim(lower($column), ?) = rtrim(lower(?), ?) AND rtrim(?, ?) <> ''",
      whereArgs: [endMarks, text.trim().replaceAll('ʔ', '7'), endMarks, text, endMarks],
      orderBy: 'id ASC',
      limit: 1,
    );
    return rows.isEmpty ? null : EverydayPhrase.fromMap(rows.first);
  }

  /// Searches the Grade 8, 9 and 10 textbook exercises.
  Future<List<MeezeExercise>> searchMeezeExercises({String query = '', String grade = '', int limit = 100}) async {
    final db = await database;
    final q = query.trim();
    List<Map<String, dynamic>> rows;
    if (q.isEmpty && grade.isEmpty) {
      rows = await db.query('curriculum_meeze_exercises', orderBy: 'id ASC', limit: limit);
    } else if (q.isEmpty && grade.isNotEmpty) {
      rows = await db.query(
        'curriculum_meeze_exercises',
        where: 'grade = ?',
        whereArgs: [grade],
        orderBy: 'id ASC',
        limit: limit,
      );
    } else {
      final likeQ = '%$q%';
      rows = await db.query(
        'curriculum_meeze_exercises',
        where: 'gofatho_prompt_latin LIKE ? OR english_translation LIKE ? OR chapter_title_gofatho LIKE ?',
        whereArgs: [likeQ, likeQ, likeQ],
        orderBy: 'id ASC',
        limit: limit,
      );
    }
    return rows.map((r) => MeezeExercise.fromMap(r)).toList();
  }

  /// Loads the verses of one New Testament chapter.
  Future<List<VerseAudioClip>> getChapterAudioClips(String bookId, int chapter) async {
    final db = await database;
    final rows = await db.query(
      'verse_audio_clips',
      where: 'book_id = ? AND chapter = ?',
      whereArgs: [bookId.toUpperCase(), chapter],
      orderBy: 'id ASC',
    );
    return rows.map((r) => VerseAudioClip.fromMap(r)).toList();
  }

  /// Retrieves Community Field-Testing Corrections (Milestone 5.1)
  Future<List<TranslationFeedback>> getFeedbackList({String woreda = ''}) async {
    final db = await database;
    final rows = woreda.isEmpty
        ? await db.query('translation_feedback', orderBy: 'upvotes DESC, id DESC')
        : await db.query(
            'translation_feedback',
            where: 'woreda_dialect LIKE ?',
            whereArgs: ['%$woreda%'],
            orderBy: 'upvotes DESC, id DESC',
          );
    return rows.map((r) => TranslationFeedback.fromMap(r)).toList();
  }

  /// Saves a new 'Suggest Better Translation' correction locally in SQLite (Offline Queue)
  Future<int> insertFeedbackOffline({
    required String sourceText,
    required String sourceLang,
    required String targetLang,
    required String initialAiOutput,
    required String suggestedCorrection,
    required String fidelScript,
    required String woredaDialect,
    required String contributorRole,
    required String domainCategory,
    required String linguisticNote,
  }) async {
    final db = await database;
    final count = Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM translation_feedback')) ?? 0;
    final fbCode = 'FB-${(count + 1).toString().padLeft(3, '0')}';
    return db.insert('translation_feedback', {
      'feedback_code': fbCode,
      'source_text': sourceText,
      'source_lang': sourceLang,
      'target_lang': targetLang,
      'initial_ai_output': initialAiOutput,
      'suggested_correction': suggestedCorrection,
      'fidel_script': fidelScript,
      'woreda_dialect': woredaDialect,
      'contributor_role': contributorRole,
      'domain_category': domainCategory,
      'linguistic_note': linguisticNote,
      'status': 'Queued Offline',
      'upvotes': 1,
      'synced_to_cloud': 0,
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });
  }

  /// Remembers that the server has a suggestion, so it is not sent again.
  Future<void> markFeedbackSent(int id) async {
    final db = await database;
    await db.update(
      'translation_feedback',
      {'synced_to_cloud': 1, 'status': 'Sent'},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// Searches the 75 Gofatho Consonant Gemination Minimal Pairs (`Minniyaanne Leppiya Qaalata`)
  Future<List<GeminationMinimalPair>> searchGeminationPairs({String query = '', int limit = 75}) async {
    final db = await database;
    final q = query.trim();
    try {
      List<Map<String, dynamic>> rows;
      if (q.isEmpty) {
        rows = await db.query('gemination_minimal_pairs', orderBy: 'id ASC', limit: limit);
      } else {
        final likeQ = '%$q%';
        rows = await db.query(
          'gemination_minimal_pairs',
          where: 'leppiya_singleton_latin LIKE ? OR minniyaa_geminate_latin LIKE ? OR leppiya_english LIKE ? OR minniyaa_english LIKE ? OR leppiya_amharic LIKE ? OR minniyaa_amharic LIKE ? OR consonant_phoneme LIKE ?',
          whereArgs: [likeQ, likeQ, likeQ, likeQ, likeQ, likeQ, likeQ],
          orderBy: 'id ASC',
          limit: limit,
        );
      }
      return rows.map((r) => GeminationMinimalPair.fromMap(r)).toList();
    } catch (_) {
      return [];
    }
  }

  /// Retrieves the 250 Interactive Grade 8-10 Meeze & Gemination Ear-Training Quiz Questions (Phase 6A)
  Future<List<MeezeQuizItem>> getMeezeQuizQuestions({String category = '', int limit = 60}) async {
    final db = await database;
    try {
      final rows = category.trim().isEmpty
          ? await db.query('meeze_quiz_bank', orderBy: 'id ASC', limit: limit)
          : await db.query(
              'meeze_quiz_bank',
              where: 'quiz_category LIKE ?',
              whereArgs: ['%${category.trim()}%'],
              orderBy: 'id ASC',
              limit: limit,
            );
      return rows.map((r) => MeezeQuizItem.fromMap(r)).toList();
    } catch (_) {
      return [];
    }
  }

  /// Searches the 120 North Omotic Ometo Cognates (`Gofatho [gof] <-> Gamotho [gmv] <-> Dawuro [dwr] <-> Wolaytta [wal]`)
  Future<List<OmetoCognateEntry>> searchOmetoCognates({String query = '', int limit = 120}) async {
    final db = await database;
    final q = query.trim();
    try {
      final rows = q.isEmpty
          ? await db.query('ometo_cognate_bridge', orderBy: 'id ASC', limit: limit)
          : await db.query(
              'ometo_cognate_bridge',
              where: 'gofatho_gof_latin LIKE ? OR gamotho_gmv_latin LIKE ? OR dawuro_dwr_latin LIKE ? OR wolaytta_wal_latin LIKE ? OR english_meaning LIKE ? OR amharic_meaning LIKE ?',
              whereArgs: ['%$q%', '%$q%', '%$q%', '%$q%', '%$q%', '%$q%'],
              orderBy: 'id ASC',
              limit: limit,
            );
      return rows.map((r) => OmetoCognateEntry.fromMap(r)).toList();
    } catch (_) {
      return [];
    }
  }

  /// Searches the 3,480 Pre-Generated Forward FST Verb Conjugations & Noun Declensions (v6.1)
  Future<List<Map<String, dynamic>>> searchFstInflections({String query = '', int limit = 60}) async {
    final db = await database;
    try {
      final q = query.trim();
      if (q.isEmpty) {
        return await db.query('fst_inflection_paradigm_bank', limit: limit);
      }
      final likeQ = '%$q%';
      return await db.query(
        'fst_inflection_paradigm_bank',
        where: 'root_or_lemma LIKE ? OR surface_latin LIKE ? OR english_gloss LIKE ? OR amharic_gloss LIKE ?',
        whereArgs: [likeQ, likeQ, likeQ, likeQ],
        limit: limit,
      );
    } catch (_) {
      return [];
    }
  }

  /// Searches the 615 Sellassie Cheru (2015) IGT & Forward FST SOV Sentences (v6.1)
  Future<List<Map<String, dynamic>>> searchIgtSentences({String query = '', int limit = 50}) async {
    final db = await database;
    try {
      final q = query.trim();
      if (q.isEmpty) {
        return await db.query('sellassie_igt_corpus', limit: limit);
      }
      final likeQ = '%$q%';
      return await db.query(
        'sellassie_igt_corpus',
        where: 'gofatho_surface LIKE ? OR english_translation LIKE ? OR amharic_translation LIKE ? OR leipzig_gloss LIKE ?',
        whereArgs: [likeQ, likeQ, likeQ, likeQ],
        limit: limit,
      );
    } catch (_) {
      return [];
    }
  }
}
