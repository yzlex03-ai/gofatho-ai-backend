import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/answer_basis.dart';
import '../models/gofatho_models.dart';
import 'database_service.dart';
import 'g2p_transliterator.dart';
import 'online_problem.dart';

/// Translation, chat and sentence analysis. Each request tries, in order:
///   1. Google Gemini directly from the phone, if the user entered their own key.
///   2. The Gofatho AI server (`https://gofatho-ai-backend-1.onrender.com`).
///   3. The database on the phone, which says so when it has no answer.
///
/// When 1 or 2 fails, the result's 'notice' says why in one sentence.
///
/// The user's own Gemini key goes only to Google, never to the Gofatho AI server.
/// PRIVACY_POLICY.md describes what each request sends: keep the two in step.
class GofathoApiSyncService {
  static const String defaultProductionBackendUrl = 'https://gofatho-ai-backend-1.onrender.com';
  static const Duration renderColdStartTimeout = Duration(seconds: 35);

  static final GofathoApiSyncService instance = GofathoApiSyncService._internal();
  factory GofathoApiSyncService({String? baseUrl}) {
    if (baseUrl != null && baseUrl.isNotEmpty) {
      instance.baseUrl = baseUrl;
    }
    return instance;
  }
  GofathoApiSyncService._internal();

  /// Returns a clean server address, or null if [input] is not an https address.
  /// Plain http is refused because messages would travel unencrypted.
  static String? normalizeServerUrl(String input) {
    final uri = Uri.tryParse(input.trim());
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return null;
    return uri.toString().replaceFirst(RegExp(r'/+$'), '');
  }

  String baseUrl = defaultProductionBackendUrl;
  String geminiApiKey = '';
  String geminiModel = 'gemini-2.5-flash';
  bool lastCloudConnected = false;
  String lastBackendStatusNote = 'Ready (Render Cloud + Offline SQLite RAG)';

  static const String _gofathoSystemPrompt = '''
You are Gofatho AI (Goofatho), an expert native Gofatho (ISO 639-3: gof, North Omotic Ometo cluster, Gofa Zone, South Ethiopia — Sawla, Bulqi/Geze Gofa, Laha/Melekoza, Beto/Zala, Dembba Gofa, Oyda, Uba Debretsehay) linguist, teacher, translator, and cultural assistant.

CRITICAL GRAMMATICAL & ANTI-HALLUCINATION RULES (Sellassie Cheru 2015 & Grade 8-10 Goofatho Doona Textbooks):
1. Strict SOV (Subject-Object-Verb) constituent order: finite main verb MUST come at the end of the clause.
2. Pronouns (Nom/Acc/Poss): Taani/Tana/Ta (1SG), Neeni/Nena/Ne (2SG), I/A/A (3MSG), A/O/I (3FSG), Nuuni/Nuna/Nu (1PL), Intte/Inttena/Intte (2PL), Entti/Enttena/Entta (3PL).
3. Case & Postpositions: Nominative -y/-i, Accusative -a, Dative -s/-ko, Ablative -ppe ('from'), Locative/Instrumental -n/-ra, Abstract Nominalizer -tetha ('-ness').
4. Verbal Agreement: Present/Habitual (-ais/-ays 1SG, -asa 2SG, -ees 3MSG, -ausu/-awsu 3FSG, -oos 1PL, -eeta 2PL, -oosona 3PL); Past/Perfective (-as/-adis 1SG, -adasa 2SG, -is/-ides 3MSG, -asu/-adasu 3FSG, -ida 1PL, -ideta 2PL, -idosona 3PL); Future (-ana); Converbal (-idi for 3MS/PL, -ada for 1S/2S/3FS); Negative Imperative (-oppa/-oppite).
5. Preserve phonemic glottal stop '7' (/ʔ/) in words like lo77o (good), ba7a (not exist), na7a (child), sa7a (earth). Never confuse Gofatho with Oromo; strictly use the Gofatho data given below.
6. STRICT ANTI-HALLUCINATION: Never invent Gofatho vocabulary, dictionary definitions, or Bible verses. If a requested word is absent from the data given below, say so and that it needs native-speaker review.
7. Text marked "rough gloss" was made by a program that replaced single words. Use it only as a hint to the Gofatho sentence, never as its translation.

Always respond with a valid JSON object containing these exact keys:
{
  "gofatho_latin": "Primary response or translation in authentic Gofatho Latin orthography",
  "gofatho_fidel": "Gofatho Ethiopic Extended-A Fidel script version",
  "amharic": "Complete Amharic (አማርኛ) translation and explanation",
  "english": "Complete English translation and explanation",
  "grammar_notes": "Concise morphological & cultural explanation (highlighting roots, SOV order, suffixes, and Goofa Woga context)"
}
''';

  static String _gloss(String lang, String text, bool isMachine) =>
      isMachine ? '$lang, word by word: $text' : '$lang: $text';

  /// The entries on the phone that are related to a query, for the user to look up.
  List<Map<String, String>> buildStructuredCitationsFromLocalBundle(Map<String, dynamic> bundle) {
    final citations = <Map<String, String>>[];
    final dictList = (bundle['dictionary'] as List<DictionaryEntry>? ?? []);
    final phraseList = (bundle['phrases'] as List<EverydayPhrase>? ?? []);
    final meezeList = (bundle['meeze'] as List<MeezeExercise>? ?? []);

    for (final d in dictList.take(3)) {
      citations.add({
        'category': 'Dictionary',
        'id': 'LEX-${d.id}',
        'title': '${d.headword} (${d.pos})',
        'excerpt': 'EN: ${d.english} | AM: ${d.amharic} | IPA: ${d.ipa}',
        'source': d.source,
      });
    }
    for (final p in phraseList.take(3)) {
      citations.add({
        'category': 'Phrasebook',
        'id': p.phraseCode.isNotEmpty ? p.phraseCode : 'PHR-${p.id}',
        'title': '${p.domain} (${p.phraseCode})',
        'excerpt': 'GOF: ${p.gofathoLatin}\n'
            '${_gloss('EN', p.english, p.englishIsMachine)}\n'
            '${_gloss('AM', p.amharic, p.amharicIsMachine)}',
        'source': p.source.isNotEmpty ? p.source : 'Phrasebook',
      });
    }
    for (final m in meezeList.take(2)) {
      citations.add({
        'category': 'Textbook Meeze',
        'id': m.exerciseCode.isNotEmpty ? m.exerciseCode : 'MEEZE-${m.id}',
        'title': '${m.grade} Ch.${m.chapterNum}: ${m.chapterTitleGofatho}',
        'excerpt': 'GOF: ${m.gofathoPromptLatin}\n${_gloss('EN', m.englishTranslation, true)}',
        'source': m.source.isNotEmpty ? m.source : 'SNNPR Goofatho Doona Curriculum Textbook',
      });
    }
    return citations;
  }

  /// The related entries the server sent along, or [fallbackLocalCitations] if none.
  List<Map<String, String>> _extractCloudCitations(
    Map<String, dynamic> data,
    List<Map<String, String>> fallbackLocalCitations,
  ) {
    final citations = <Map<String, String>>[];
    final ragEvidence = data['rag_evidence'] as Map<String, dynamic>?;
    final ragCitations = data['rag_citations'] as Map<String, dynamic>?;

    final topLex = (ragEvidence?['top_lexicon'] ?? ragCitations?['top_dictionary']) as List<dynamic>? ?? [];
    for (final raw in topLex.take(3)) {
      if (raw is Map) {
        citations.add({
          'category': 'Dictionary',
          'id': 'LEX-${raw['id'] ?? raw['headword'] ?? ''}',
          'title': '${raw['headword'] ?? ''} (${raw['pos'] ?? ''})',
          'excerpt': 'EN: ${raw['english'] ?? ''} | AM: ${raw['amharic'] ?? ''}',
          'source': (raw['source'] ?? 'Sellassie Cheru (2015) / Textbook Glossary').toString(),
        });
      }
    }

    final topPhr = (ragEvidence?['top_phrases'] ?? ragCitations?['top_phrases']) as List<dynamic>? ?? [];
    for (final raw in topPhr.take(3)) {
      if (raw is Map) {
        citations.add({
          'category': 'Phrasebook',
          'id': (raw['phrase_code'] ?? 'PHR').toString(),
          'title': '${raw['domain'] ?? 'Dialogue'} (${raw['phrase_code'] ?? ''})',
          'excerpt': 'GOF: ${raw['gofatho_latin'] ?? ''}\n'
              '${_gloss('EN', '${raw['english'] ?? ''}', '${raw['domain']}'.startsWith('School & Grade'))}',
          'source': (raw['source'] ?? 'Phrasebook').toString(),
        });
      }
    }

    final topIgt = (ragEvidence?['top_igt']) as List<dynamic>? ?? [];
    for (final raw in topIgt.take(2)) {
      if (raw is Map) {
        citations.add({
          'category': 'Linguistic IGT',
          'id': (raw['igt_code'] ?? 'IGT').toString(),
          'title': 'Sellassie Cheru (2015) ${raw['igt_code'] ?? ''}',
          'excerpt': '${raw['gofatho_surface'] ?? ''} -> ${raw['leipzig_gloss'] ?? ''} (${raw['english_translation'] ?? ''})',
          'source': (raw['citation'] ?? 'Sellassie Cheru (2015) AAU PhD Dissertation').toString(),
        });
      }
    }

    return citations.isNotEmpty ? citations : fallbackLocalCitations;
  }

  /// Checks live Render backend `/api/v1/health` with a 35s timeout for Render Free cold starts
  Future<Map<String, dynamic>> checkCloudHealth() async {
    try {
      final resp = await http
          .get(Uri.parse('$baseUrl/api/v1/health'))
          .timeout(renderColdStartTimeout);
      if (resp.statusCode == 200) {
        final body = jsonDecode(resp.body) as Map<String, dynamic>;
        lastCloudConnected = true;
        lastBackendStatusNote = 'Connected to Render Cloud (${body['status'] ?? 'ok'})';
        return {
          'reachable': true,
          'status': body['status'] ?? 'ok',
          'db_ready': body['db_ready'] ?? true,
          'engine': body['engine'] ?? 'Gofatho AI FastAPI v6.2',
        };
      }
    } catch (_) {}
    lastCloudConnected = false;
    lastBackendStatusNote = 'Offline SQLite RAG Active (Cloud server waking or unreachable)';
    return {
      'reachable': false,
      'status': 'offline_fallback',
      'db_ready': false,
    };
  }

  /// Formats the on-device SQLite RAG bundle into a compact grounding block for Gemini 2.5 Flash
  String _formatRagBundleForPrompt(Map<String, dynamic> bundle) {
    final dictList = (bundle['dictionary'] as List<DictionaryEntry>? ?? []);
    final phraseList = (bundle['phrases'] as List<EverydayPhrase>? ?? []);
    final meezeList = (bundle['meeze'] as List<MeezeExercise>? ?? []);

    final sb = StringBuffer('=== MATCHING GOFATHO DATA ===\n');
    if (dictList.isNotEmpty) {
      sb.writeln('[1. Matched Dictionary Entries]:');
      for (final d in dictList) {
        sb.writeln('  • [LEX-${d.id}] ${d.headword} (${d.pos}): EN="${d.english}" | AM="${d.amharic}" | Source="${d.source}"');
      }
    }
    if (phraseList.isNotEmpty) {
      sb.writeln('[2. Matched Phrasebook Entries]:');
      for (final p in phraseList) {
        sb.writeln('  • [${p.phraseCode} - ${p.domain}] GOF="${p.gofathoLatin}"'
            ' | ${p.amharicIsMachine ? 'AM rough gloss' : 'AM'}="${p.amharic}"'
            ' | ${p.englishIsMachine ? 'EN rough gloss' : 'EN'}="${p.english}"');
      }
    }
    if (meezeList.isNotEmpty) {
      sb.writeln('[3. Matched Grade 8-10 Goofatho Doona Textbook Exercises]:');
      for (final m in meezeList) {
        sb.writeln('  • [${m.exerciseCode} - ${m.grade} Ch.${m.chapterNum} - ${m.chapterTitleGofatho}] ${m.gofathoPromptLatin} | EN rough gloss="${m.englishTranslation}"');
      }
    }
    return sb.toString();
  }

  /// Asks Google Gemini directly from the phone, with the related entries on the phone.
  /// Gives either an answer or the [geminiProblem] that stopped it.
  Future<({Map<String, dynamic>? answer, String problem})> _callDirectGeminiWithRag({
    required String userPrompt,
    required Map<String, dynamic> ragBundle,
  }) async {
    final key = geminiApiKey.trim();

    final uri = Uri.parse(
      'https://generativelanguage.googleapis.com/v1beta/models/$geminiModel:generateContent',
    );
    final ragContextText = _formatRagBundleForPrompt(ragBundle);
    final fullPrompt = '$ragContextText\n=== USER REQUEST ===\n$userPrompt';

    try {
      final resp = await http
          .post(
            uri,
            headers: {'Content-Type': 'application/json', 'x-goog-api-key': key},
            body: jsonEncode({
              'systemInstruction': {
                'parts': [
                  {'text': _gofathoSystemPrompt}
                ]
              },
              'contents': [
                {
                  'role': 'user',
                  'parts': [
                    {'text': fullPrompt}
                  ]
                }
              ],
              'generationConfig': {
                'temperature': 0.2,
                'responseMimeType': 'application/json',
              },
            }),
          )
          .timeout(const Duration(seconds: 25));

      if (resp.statusCode == 200) {
        final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
        final candidates = decoded['candidates'] as List<dynamic>? ?? [];
        if (candidates.isNotEmpty) {
          final content = candidates.first['content'] as Map<String, dynamic>? ?? {};
          final parts = content['parts'] as List<dynamic>? ?? [];
          if (parts.isNotEmpty) {
            final rawJson = (parts.first['text'] ?? '').toString();
            final answer = jsonDecode(rawJson) as Map<String, dynamic>;
            if ((answer['gofatho_latin'] ?? '').toString().isNotEmpty) return (answer: answer, problem: '');
          }
        }
      }
      return (answer: null, problem: geminiProblem(status: resp.statusCode));
    } catch (e) {
      return (answer: null, problem: geminiProblem(error: e));
    }
  }

  /// Answers a chat message. The result's 'basis' is an [AnswerBasis], and 'notice'
  /// says why an online service gave no answer.
  Future<Map<String, dynamic>> chatWithNativeGofathoAi({
    required String message,
    String topic = 'general',
    List<Map<String, String>> history = const [],
  }) async {
    final ragBundle = await GofathoDatabaseService.instance.retrieveLocalRagBundle(message);
    final dictList = (ragBundle['dictionary'] as List<DictionaryEntry>? ?? []);
    final phraseList = (ragBundle['phrases'] as List<EverydayPhrase>? ?? []);
    final meezeList = (ragBundle['meeze'] as List<MeezeExercise>? ?? []);
    final localCitations = buildStructuredCitationsFromLocalBundle(ragBundle);

    final problems = <String>[];

    // 1. Google Gemini with the user's own key.
    if (geminiApiKey.trim().length >= 10) {
      final histText = history
          .take(6)
          .map((h) => '${(h['role'] ?? 'user').toUpperCase()}: ${h['latin'] ?? h['text'] ?? ''}')
          .join('\n');
      final (answer: gemRes, :problem) = await _callDirectGeminiWithRag(
        userPrompt: 'Topic Mode: $topic\nHistory:\n$histText\n\nUser Message: $message',
        ragBundle: ragBundle,
      );
      if (gemRes != null) {
        final gofLat = gemRes['gofatho_latin'].toString();
        return {
          'basis': AnswerBasis.ai,
          'gofatho_latin': gofLat,
          'gofatho_fidel': GofathoG2PTransliterator.latinToFidel(gofLat),
          'amharic': (gemRes['amharic'] ?? '').toString(),
          'english': (gemRes['english'] ?? '').toString(),
          'grammar_notes': (gemRes['grammar_notes'] ?? '').toString(),
          'citations': localCitations,
        };
      }
      problems.add(problem);
    }

    // 2. The Gofatho AI server. The free host can take 35 seconds to wake up.
    try {
      final resp = await http
          .post(
            Uri.parse('$baseUrl/api/v1/chat'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'message': message, 'topic': topic}),
          )
          .timeout(renderColdStartTimeout);
      if (resp.statusCode == 200) {
        lastCloudConnected = true;
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final basis = AnswerBasis.fromServerMode((data['mode'] ?? '').toString());
        return {
          'basis': basis,
          'gofatho_latin': (data['gofatho_latin'] ?? '').toString(),
          'gofatho_fidel': (data['gofatho_fidel'] ?? '').toString(),
          'amharic': (data['amharic'] ?? '').toString(),
          'english': (data['english'] ?? '').toString(),
          'grammar_notes': (data['grammar_notes'] ?? '').toString(),
          'citations': basis == AnswerBasis.notFound
              ? <Map<String, String>>[]
              : _extractCloudCitations(data, localCitations),
          'notice': problems.join(' '),
        };
      }
      problems.add(serverProblem(status: resp.statusCode));
    } catch (e) {
      lastCloudConnected = false;
      problems.add(serverProblem(error: e));
    }

    // 3. The closest entry in the database on the phone.
    return {
      ...offlineChatAnswer(message, dictList, phraseList, meezeList),
      'citations': localCitations,
      'notice': problems.join(' '),
    };
  }

  /// Picks the best entry to show for [message] without internet. Entries with a
  /// full translation come first, word-by-word glosses last.
  static Map<String, dynamic> offlineChatAnswer(
    String message,
    List<DictionaryEntry> dictList,
    List<EverydayPhrase> phraseList,
    List<MeezeExercise> meezeList,
  ) {
    Map<String, dynamic> answer(AnswerBasis basis, String latin, String am, String en, String notes) => {
          'basis': basis,
          'gofatho_latin': latin,
          'gofatho_fidel': GofathoG2PTransliterator.latinToFidel(latin),
          'amharic': am,
          'english': en,
          'grammar_notes': notes,
        };

    final translated = phraseList.where((p) => !p.englishIsMachine);
    if (translated.isNotEmpty) {
      final p = translated.first;
      return answer(AnswerBasis.closestMatch, p.gofathoLatin, p.amharicIsMachine ? '' : p.amharic, p.english,
          p.morphemeBreakdown);
    }
    if (dictList.isNotEmpty) {
      final d = dictList.first;
      return answer(AnswerBasis.closestMatch, d.headword, d.amharic, '${d.english} (${d.pos})', '');
    }
    if (phraseList.isNotEmpty) {
      final p = phraseList.first;
      return answer(AnswerBasis.wordByWord, p.gofathoLatin, p.amharic, p.english, p.morphemeBreakdown);
    }
    if (meezeList.isNotEmpty) {
      final m = meezeList.first;
      return answer(AnswerBasis.wordByWord, m.gofathoPromptLatin, m.amharicTranslation, m.englishTranslation,
          m.morphemeGloss);
    }
    return {
      'basis': AnswerBasis.notFound,
      'gofatho_latin': '',
      'gofatho_fidel': '',
      'amharic': '',
      'english': 'Nothing on this phone matches "$message". Searching for a single word may help.',
      'grammar_notes': '',
    };
  }

  /// Translates between Gofa (Latin or Fidel letters), Amharic and English.
  /// The result's 'basis' is an [AnswerBasis] saying how it was made, and
  /// 'match' names the phrase or word that was found when it isn't exactly [text].
  /// 'notice' says why an online service gave no answer.
  Future<Map<String, dynamic>> translate({
    required String text,
    required String srcLang,
    required String tgtLang,
  }) async {
    final cleanInput = text.trim();

    // 1. Latin and Fidel letters are converted by rule, on the phone.
    if (srcLang.startsWith('gof') && tgtLang.startsWith('gof')) {
      final fidel = srcLang == 'gof_Ethi' ? cleanInput : GofathoG2PTransliterator.latinToFidel(cleanInput);
      return {
        'translation': switch (tgtLang) {
          _ when srcLang == tgtLang => cleanInput,
          'gof_Ethi' => fidel,
          _ => GofathoG2PTransliterator.fidelToLatin(cleanInput),
        },
        'fidel_script': fidel,
        'basis': AnswerBasis.letters,
        'citations': <Map<String, String>>[],
      };
    }

    final db = GofathoDatabaseService.instance;
    final ragBundle = await db.retrieveLocalRagBundle(cleanInput);
    final localCitations = buildStructuredCitationsFromLocalBundle(ragBundle);

    // 2. A phrasebook entry that says exactly this, with a full translation, is
    //    better than anything a program makes, and needs no internet.
    final exactPhrase = await db.findExactPhrase(cleanInput, srcLang);
    if (exactPhrase != null && exactPhrase.hasFullText(srcLang) && exactPhrase.hasFullText(tgtLang)) {
      return {
        'translation': exactPhrase.textIn(tgtLang),
        'fidel_script': exactPhrase.gofathoFidel,
        'basis': AnswerBasis.phrasebook,
        'citations': localCitations,
      };
    }

    final problems = <String>[];

    // 3. Google Gemini with the user's own key.
    if (geminiApiKey.trim().length >= 10) {
      final (answer: gemRes, :problem) = await _callDirectGeminiWithRag(
        userPrompt: 'Translate from $srcLang to $tgtLang: "$cleanInput"',
        ragBundle: ragBundle,
      );
      if (gemRes != null) {
        final gofLat = gemRes['gofatho_latin'].toString();
        final gofFid = GofathoG2PTransliterator.latinToFidel(gofLat);
        final out = switch (tgtLang) {
          'gof_Latn' => gofLat,
          'gof_Ethi' => gofFid,
          'amh_Ethi' => (gemRes['amharic'] ?? '').toString(),
          _ => (gemRes['english'] ?? '').toString(),
        };
        if (out.isNotEmpty) {
          return {
            'translation': out,
            'fidel_script': gofFid,
            'basis': AnswerBasis.ai,
            'citations': localCitations,
          };
        }
      }
      problems.add(problem.isEmpty ? geminiProblem(status: 200) : problem);
    }

    // 4. The Gofatho AI server. The free host can take 35 seconds to wake up.
    try {
      final resp = await http
          .post(
            Uri.parse('$baseUrl/api/v1/translate'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'text': cleanInput,
              'source_lang': srcLang,
              'target_lang': tgtLang,
            }),
          )
          .timeout(renderColdStartTimeout);
      if (resp.statusCode == 200) {
        lastCloudConnected = true;
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final basis = AnswerBasis.fromServerMode((data['engine_mode'] ?? '').toString());
        final translation = (data['translation'] ?? '').toString();
        final gofa = srcLang.startsWith('gof')
            ? cleanInput
            : tgtLang.startsWith('gof')
                ? translation
                : (data['gofatho_latin'] ?? '').toString();
        return {
          'translation': translation,
          'fidel_script': basis == AnswerBasis.notFound ? '' : GofathoG2PTransliterator.latinToFidel(gofa),
          'basis': basis,
          'citations': basis == AnswerBasis.notFound ? <Map<String, String>>[] : localCitations,
          'notice': problems.join(' '),
        };
      }
      problems.add(serverProblem(status: resp.statusCode));
    } catch (e) {
      lastCloudConnected = false;
      problems.add(serverProblem(error: e));
    }

    // 5. The closest entry in the database on the phone.
    final phrases = await db.searchPhrasebook(query: cleanInput, limit: 20);
    final words = await db.searchDictionary(query: cleanInput, limit: 80);
    return {
      ...offlineTranslation(cleanInput, srcLang, tgtLang, phrases, words),
      'citations': localCitations,
      'notice': problems.join(' '),
    };
  }

  /// Picks the best entry for [text] among the rows found on the phone: an exact
  /// word, then a phrase with a full translation, then a similar word, and a
  /// word-by-word gloss only when there is nothing else.
  static Map<String, dynamic> offlineTranslation(
    String text,
    String srcLang,
    String tgtLang,
    List<EverydayPhrase> phrases,
    List<DictionaryEntry> words,
  ) {
    String wordIn(DictionaryEntry d) => switch (tgtLang) {
          'amh_Ethi' => d.amharic,
          'gof_Latn' => d.headword,
          'gof_Ethi' => GofathoG2PTransliterator.latinToFidel(d.headword),
          _ => d.english,
        };
    Map<String, dynamic> fromWord(DictionaryEntry d, {required bool exact}) => {
          'translation': wordIn(d),
          'fidel_script': GofathoG2PTransliterator.latinToFidel(d.headword),
          'basis': exact ? AnswerBasis.dictionary : AnswerBasis.closestMatch,
          if (!exact) 'match': '${d.headword}: ${d.english}',
        };
    Map<String, dynamic> fromPhrase(EverydayPhrase p, AnswerBasis basis) => {
          'translation': p.textIn(tgtLang),
          'fidel_script': p.gofathoFidel,
          'basis': basis,
          'match': p.textIn(srcLang),
        };

    final word = pickDictionaryEntry(words.where((d) => wordIn(d).isNotEmpty).toList(), text, srcLang);
    if (word != null && word.exact) return fromWord(word.entry, exact: true);
    for (final p in phrases) {
      if (p.hasFullText(srcLang) && p.hasFullText(tgtLang)) return fromPhrase(p, AnswerBasis.closestMatch);
    }
    if (word != null) return fromWord(word.entry, exact: false);
    for (final p in phrases) {
      if (p.textIn(tgtLang).isNotEmpty) return fromPhrase(p, AnswerBasis.wordByWord);
    }

    return {
      'translation': tgtLang == 'amh_Ethi'
          ? '«$text» በኦፍላይን የጎፋኛ መዝገበ-ቃላት ወይም የዕለት ተዕለት ሐረጎች ውስጥ አልተገኘም።'
          : '"$text" was not found in the dictionary or phrasebook on the phone.',
      'fidel_script': '',
      'basis': AnswerBasis.notFound,
    };
  }

  /// Sends the suggestions the server does not have yet, and remembers each one it took.
  Future<FeedbackSendResult> sendPendingFeedback() async {
    final db = GofathoDatabaseService.instance;
    final pending = (await db.getFeedbackList()).where((f) => !f.syncedToCloud).toList();

    var sent = 0;
    var problem = '';
    for (final f in pending) {
      try {
        final resp = await http
            .post(
              Uri.parse('$baseUrl/api/v1/feedback'),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({
                'source_text': f.sourceText,
                'source_lang': f.sourceLang,
                'suggested_gofatho_latin': f.suggestedCorrection,
                'suggested_gofatho_fidel': f.fidelScript,
                'contributor_woreda': f.woredaDialect,
                'notes': f.linguisticNote,
              }),
            )
            .timeout(renderColdStartTimeout);
        if (resp.statusCode == 200) {
          await db.markFeedbackSent(f.id);
          sent++;
          continue;
        }
        problem = serverProblem(status: resp.statusCode);
        // Only this suggestion was refused, so the next one may still go.
        if (resp.statusCode == 413 || resp.statusCode == 422) continue;
        break;
      } catch (e) {
        problem = serverProblem(error: e);
        break;
      }
    }
    return FeedbackSendResult(sent: sent, waiting: pending.length - sent, problem: problem);
  }

  /// Calls Cloud `/api/v1/morph/analyze_sentence` (Phase I.2) or synthesizes a 4-tier
  /// Interlinear Leipzig Glossing (IGT) & SOV Constituent Role analysis locally offline.
  Future<Map<String, dynamic>> analyzeSentenceInterlinearSOV(String sentence) async {
    final clean = sentence.trim();
    if (clean.isEmpty) {
      return {
        'token_count': 0,
        'word_order_typology': 'SOV (Subject-Object-Verb Head-Final North Omotic)',
        'interlinear_tiers': <String, String>{},
        'tokens': <Map<String, dynamic>>[],
        'compositional_english_gloss': '',
      };
    }

    try {
      final resp = await http
          .post(
            Uri.parse('$baseUrl/api/v1/morph/analyze_sentence'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'sentence': clean}),
          )
          .timeout(renderColdStartTimeout);
      if (resp.statusCode == 200) {
        lastCloudConnected = true;
        return jsonDecode(resp.body) as Map<String, dynamic>;
      }
    } catch (_) {
      lastCloudConnected = false;
    }

    // Offline On-Device Fallback using GofathoG2PTransliterator & Local SQLite Dictionary
    final rawWords = clean
        .split(RegExp(r'\s+'))
        .map((w) => w.replaceAll(RegExp(r'[^A-Za-z7\u1200-\u137F\uAB00-\uAB2F]'), ''))
        .where((w) => w.isNotEmpty)
        .toList();
    final total = rawWords.length;
    final surfaceTier = <String>[];
    final morphemeTier = <String>[];
    final leipzigTier = <String>[];
    final tokensOut = <Map<String, dynamic>>[];

    for (var i = 0; i < total; i++) {
      final w = rawWords[i];
      final morphs = GofathoG2PTransliterator.analyzeWordMorphemes(w);
      final rootStem = morphs.isNotEmpty ? (morphs.first['morpheme'] ?? w) : w;
      final lexHits = await GofathoDatabaseService.instance.searchDictionary(query: rootStem, limit: 1);
      final enBase = lexHits.isNotEmpty
          ? lexHits.first.english.split(';').first.split(',').first.trim()
          : (morphs.isNotEmpty ? (morphs.first['gloss'] ?? 'stem') : 'stem');
      final sufBreak = morphs.map((m) => m['morpheme'] ?? '').join('');
      final sufGloss = morphs.map((m) => (m['gloss'] ?? '').split(' ').first).join('-');

      String role = 'CONSTITUENT_STEM';
      if (i == total - 1 && total >= 2) {
        role = 'V_PREDICATE (SOV Clause-Final Finite Verb)';
      } else if (w.toLowerCase().endsWith('ppe') || w.toLowerCase().endsWith('ra') || w.toLowerCase().endsWith('n')) {
        role = 'OBLIQUE_PP (Postpositional / Case-Marked Adjunct)';
      } else if (i == 0) {
        role = 'S_SUBJECT (Nominative Subject NP)';
      } else {
        role = 'O_OBJECT_OR_MODIFIER (Pre-Verbal Object / Nominal Modifier)';
      }

      surfaceTier.add(w);
      morphemeTier.add(sufBreak.isNotEmpty ? sufBreak : w);
      leipzigTier.add(sufGloss.isNotEmpty ? '$enBase-$sufGloss' : enBase);
      tokensOut.add({
        'surface': w,
        'gofatho_fidel': GofathoG2PTransliterator.latinToFidel(w),
        'root_lemma': lexHits.isNotEmpty ? lexHits.first.headword : rootStem,
        'english_gloss': enBase,
        'sov_role': role,
        'morpheme_segmentation': sufBreak.isNotEmpty ? sufBreak : w,
        'leipzig_gloss': sufGloss.isNotEmpty ? '$enBase-$sufGloss' : enBase,
      });
    }

    return {
      'input_sentence': clean,
      'gofatho_latin': clean,
      'gofatho_fidel': GofathoG2PTransliterator.latinToFidel(clean),
      'token_count': total,
      'word_order_typology': 'SOV (Subject-Object-Verb Head-Final North Omotic)',
      'interlinear_tiers': {
        'tier_1_surface_latin': surfaceTier.join('  '),
        'tier_2_surface_fidel': GofathoG2PTransliterator.latinToFidel(clean),
        'tier_3_morpheme_break': morphemeTier.join('  '),
        'tier_4_leipzig_gloss': leipzigTier.join('  '),
      },
      'tokens': tokensOut,
    };
  }
}

/// What came of sending the saved suggestions.
class FeedbackSendResult {
  final int sent;
  final int waiting;
  final String problem;
  const FeedbackSendResult({required this.sent, required this.waiting, required this.problem});

  /// One line for the user.
  String get message => [
        if (sent == 0 && waiting == 0) 'Nothing new to send.',
        if (sent > 0) 'Sent $sent ${sent == 1 ? 'suggestion' : 'suggestions'}.',
        if (waiting > 0) '$waiting still to send. $problem',
      ].join(' ');
}
