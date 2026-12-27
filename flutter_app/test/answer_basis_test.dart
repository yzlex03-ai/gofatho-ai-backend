import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gofatho_ai/models/answer_basis.dart';
import 'package:gofatho_ai/models/gofatho_models.dart';
import 'package:gofatho_ai/services/api_sync_service.dart';
import 'package:gofatho_ai/widgets/answer_basis_label.dart';

// Rows copied from the shipped database.
final everyday = EverydayPhrase.fromMap({
  'id': 17,
  'phrase_code': 'PHR-017',
  'domain': 'Market & Commerce (Giya)',
  'gofatho_latin': 'Taani giyaa baanaw koyays.',
  'gofatho_fidel': 'ታአኒ ጊያአ ባአናው ኮያይስ።',
  'amharic': 'እኔ ወደ ገበያ መሄድ እፈልጋለሁ።',
  'english': 'I want to go to the market.',
});
final fieldwork = EverydayPhrase.fromMap({
  'id': 180,
  'phrase_code': 'PHR-0180',
  'domain': 'Kinship, Marriage & Tradition (Woga)',
  'gofatho_latin': 'iza paqqadikko',
  'gofatho_fidel': 'ኢዛ ፓቃዲኮ',
  'amharic': 'ኢዛ ፓቃዲኮ',
  'english': 'If the family permits,',
});
final proverb = EverydayPhrase.fromMap({
  'id': 733,
  'domain': 'Proverbs, Idioms & Riddles (Bila Oda)',
  'gofatho_latin': 'Iiti iita wode ashshees. — Traditional Proverb',
  'amharic': 'ክፉ ለክፉ ቀን ይደርሳል።',
  'english': 'Even a difficult person/thing saves you in a time of crisis.',
});
final textbook = EverydayPhrase.fromMap({
  'id': 1000,
  'phrase_code': 'PHR-1000',
  'domain': 'School & Grade 10 Meeze Exercises (Timirtte)',
  'gofatho_latin': 'Bolol gada bolla woxxaa E.',
  'gofatho_fidel': 'ቦሎል ጋዳ ቦላ ዎጣ ኤ',
  'amharic': 'ቦሎል ጋዳ በላይ ዎጣ ኤ',
  'english': 'Bolol gada on/about woxxaa e.',
});

DictionaryEntry word(String headword, String english, [String amharic = '']) =>
    DictionaryEntry.fromMap({'headword': headword, 'english': english, 'amharic': amharic, 'pos': 'N'});

void main() {
  test('knows which phrase translations a program made', () {
    expect([everyday.englishIsMachine, everyday.amharicIsMachine], [false, false]);
    expect([fieldwork.englishIsMachine, fieldwork.amharicIsMachine], [false, true]);
    expect([proverb.englishIsMachine, proverb.amharicIsMachine], [false, false]);
    expect([textbook.englishIsMachine, textbook.amharicIsMachine], [true, true]);
  });

  test('reads the server modes, and treats an unknown one as made by a program', () {
    expect(AnswerBasis.fromServerMode('gemini_2.5_flash_rag'), AnswerBasis.ai);
    expect(AnswerBasis.fromServerMode('offline_unverified_refusal'), AnswerBasis.notFound);
    expect(AnswerBasis.fromServerMode('adversarial_anti_hallucination_refusal'), AnswerBasis.notFound);
    expect(AnswerBasis.fromServerMode('offline_sqlite_rag_synthesis'), AnswerBasis.closestMatch);
    expect(AnswerBasis.fromServerMode('offline_morphological_rag'), AnswerBasis.wordByWord);
    expect(AnswerBasis.fromServerMode('exact_phrasebook_match'), AnswerBasis.wordByWord);
    expect(AnswerBasis.fromServerMode(''), AnswerBasis.wordByWord);
  });

  test('no label claims that anything is verified', () {
    for (final basis in AnswerBasis.values) {
      expect(basis.label.toLowerCase(), isNot(contains('verified')));
    }
    expect(AnswerBasis.ai.needsCare, isTrue);
    expect(AnswerBasis.wordByWord.needsCare, isTrue);
  });

  group('pickDictionaryEntry', () {
    test('prefers the exact word over the first search hit', () {
      final hits = [word('deeshsha', 'a goat.'), word('b-', 'to go.')];
      final found = pickDictionaryEntry(hits, 'Go', 'eng_Latn')!;
      expect(found.entry.headword, 'b-');
      expect(found.exact, isTrue);
    });

    test('says when only part of a word matched', () {
      final found = pickDictionaryEntry([word('deeshsha', 'a goat.')], 'go', 'eng_Latn')!;
      expect(found.exact, isFalse);
    });

    test('matches Gofa stems and Amharic meanings', () {
      expect(pickDictionaryEntry([word('aadh-', 'to pass.')], 'aadh', 'gof_Latn')!.exact, isTrue);
      expect(pickDictionaryEntry([word('keethi', 'house', 'ቤት፣ መኖሪያ')], 'ቤት', 'amh_Ethi')!.exact, isTrue);
      expect(pickDictionaryEntry([], 'x', 'gof_Latn'), isNull);
    });
  });

  group('offline translation', () {
    Map<String, dynamic> run(String text, String src, String tgt,
            {List<EverydayPhrase> phrases = const [], List<DictionaryEntry> words = const []}) =>
        GofathoApiSyncService.offlineTranslation(text, src, tgt, phrases, words);

    test('an exact dictionary word is named as such', () {
      final res = run('market', 'eng_Latn', 'gof_Latn', phrases: [everyday], words: [word('giyaa', 'market')]);
      expect(res['translation'], 'giyaa');
      expect(res['basis'], AnswerBasis.dictionary);
      expect(res['match'], isNull);
    });

    test('a phrase that only contains the text is the closest match, with what was found', () {
      final res = run('giyaa', 'gof_Latn', 'eng_Latn', phrases: [textbook, everyday]);
      expect(res['translation'], everyday.english);
      expect(res['basis'], AnswerBasis.closestMatch);
      expect(res['match'], everyday.gofathoLatin);
    });

    test('a program-made gloss is the last choice and is labelled', () {
      final res = run('woxxaa', 'gof_Latn', 'eng_Latn', phrases: [textbook]);
      expect(res['basis'], AnswerBasis.wordByWord);
      final amharic = run('paqqadikko', 'gof_Latn', 'amh_Ethi', phrases: [fieldwork]);
      expect(amharic['basis'], AnswerBasis.wordByWord);
    });

    test('a word without Amharic is not shown as an empty translation', () {
      final res = run('toga', 'gof_Latn', 'amh_Ethi', words: [word('toga', 'riding a horse or a mule.')]);
      expect(res['basis'], AnswerBasis.notFound);
      expect(res['translation'], contains('toga'));
    });
  });

  test('offline chat shows a full translation before a gloss, and invents nothing', () {
    final exercise = MeezeExercise.fromMap({'gofatho_prompt_latin': 'Ooso', 'english_translation': 'Work'});
    final best = GofathoApiSyncService.offlineChatAnswer('market', [], [textbook, everyday], [exercise]);
    expect(best['english'], everyday.english);
    expect(best['basis'], AnswerBasis.closestMatch);

    final noAmharic = GofathoApiSyncService.offlineChatAnswer('family', [], [fieldwork], []);
    expect(noAmharic['amharic'], isEmpty);

    final gloss = GofathoApiSyncService.offlineChatAnswer('ooso', [], [], [exercise]);
    expect(gloss['basis'], AnswerBasis.wordByWord);

    final none = GofathoApiSyncService.offlineChatAnswer('xyz', [], [], []);
    expect(none['basis'], AnswerBasis.notFound);
    expect(none['gofatho_latin'], isEmpty);
  });

  test('Latin and Fidel letters are changed on the phone, labelled as a rule', () async {
    final res = await GofathoApiSyncService.instance
        .translate(text: 'Saro', srcLang: 'gof_Latn', tgtLang: 'gof_Ethi');
    expect(res['basis'], AnswerBasis.letters);
    expect(res['translation'], res['fidel_script']);
  });

  test('the shipped sample corrections are not shown as sent in by people', () {
    expect(TranslationFeedback.fromMap({'id': 1, 'synced_to_cloud': 1}).isSample, isTrue);
    expect(TranslationFeedback.fromMap({'id': 9, 'synced_to_cloud': 0}).isSample, isFalse);
    expect(TranslationFeedback.fromMap({'id': 9, 'synced_to_cloud': 1}).isSample, isFalse);
  });

  testWidgets('a program-made line is named as word by word', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: Column(children: [
          AnswerBasisLabel(AnswerBasis.ai),
          GlossLine(language: 'EN', text: 'I want to go.', isMachine: false),
          GlossLine(language: 'AM', text: 'ዎጣ', isMachine: true),
          GlossLine(language: 'EN', text: '', isMachine: true),
        ]),
      ),
    ));
    expect(find.text('Written by AI, may be wrong'), findsOneWidget);
    expect(find.text('EN: I want to go.'), findsOneWidget);
    expect(find.text('AM, word by word: ዎጣ'), findsOneWidget);
    expect(find.text('EN, word by word: '), findsNothing);
  });
}
