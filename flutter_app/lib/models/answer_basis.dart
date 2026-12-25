import 'gofatho_models.dart';

/// How a translation or chat answer was made, so the app can say it plainly.
///
/// No label says "verified": no fluent speaker has reviewed the data yet.
enum AnswerBasis {
  letters('Letters changed by rule', needsCare: false),
  phrasebook('From the phrasebook', needsCare: false),
  dictionary('From the dictionary', needsCare: false),
  closestMatch('Closest match, not an exact translation'),
  wordByWord('Word by word, made by a program'),
  ai('Written by AI, may be wrong'),
  notFound('Not found');

  const AnswerBasis(this.label, {this.needsCare = true});

  /// Shown next to the answer.
  final String label;

  /// Whether the answer should be drawn as one to double-check.
  final bool needsCare;

  /// Reads the server's `engine_mode` (translate) or `mode` (chat).
  /// Anything unknown counts as made by a program.
  static AnswerBasis fromServerMode(String mode) {
    if (mode.startsWith('gemini')) return AnswerBasis.ai;
    if (mode.contains('refusal')) return AnswerBasis.notFound;
    if (mode == 'offline_sqlite_rag_synthesis') return AnswerBasis.closestMatch;
    return AnswerBasis.wordByWord;
  }
}

/// Finds the dictionary entry that best fits [text], and whether it fits exactly.
///
/// [entries] are the rows a search returned. A search matches parts of words, so
/// its first row alone says little: "go" also finds "goat".
({DictionaryEntry entry, bool exact})? pickDictionaryEntry(
  List<DictionaryEntry> entries,
  String text,
  String sourceLang,
) {
  if (entries.isEmpty) return null;
  String clean(String s) => s
      .toLowerCase()
      .replaceAll('ʔ', '7')
      .replaceAll(RegExp(r'^[\s\-]+|[\s\-.?!።]+$'), '')
      .replaceFirst(RegExp(r'^(to|a|an|the)\s+'), '');
  final wanted = clean(text);

  bool isExact(DictionaryEntry e) {
    if (wanted.isEmpty) return false;
    if (sourceLang.startsWith('gof')) return clean(e.headword) == wanted;
    final meanings = sourceLang.startsWith('amh') ? e.amharic : e.english;
    return meanings.split(RegExp(r'[;,/().፣፤]')).any((m) => clean(m) == wanted);
  }

  for (final entry in entries) {
    if (isExact(entry)) return (entry: entry, exact: true);
  }
  return (entry: entries.first, exact: false);
}
