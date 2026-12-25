import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../l10n/app_localizations.dart';
import '../models/gofatho_models.dart';
import '../services/database_service.dart';
import '../services/speech_service.dart';

/// New Testament reader: Gofa in Latin and Fidel letters, with word-by-word
/// machine help in English and Amharic.
///
/// The app holds no Bible recordings. "Read aloud" uses the phone's own voice
/// (see [GofathoSpeechService]).
class AudioBibleScreen extends StatefulWidget {
  final GofathoLocalizations i18n;
  const AudioBibleScreen({super.key, required this.i18n});

  static const String machineHelpNotice =
      'The English and Amharic lines are word-by-word machine help, not a Bible translation.';

  /// The database stores the Amharic help as "Gofa Fidel text [Amharic words]".
  /// Returns only the Amharic words.
  static String amharicHelp(String stored) {
    final match = RegExp(r'\[([^\[\]]*)\]\s*$').firstMatch(stored);
    return (match?.group(1) ?? stored).trim();
  }

  @override
  State<AudioBibleScreen> createState() => _AudioBibleScreenState();
}

class _AudioBibleScreenState extends State<AudioBibleScreen> {
  static const Map<String, Map<String, dynamic>> _ntBooks = {
    'MAT': {'lat': 'Maatoosa', 'fid': 'ማቶሳ', 'ch': 28},
    'MRK': {'lat': 'Marqqoosa', 'fid': 'ማርቆሳ', 'ch': 16},
    'LUK': {'lat': 'Luuqaasa', 'fid': 'ሉቃሳ', 'ch': 24},
    'JHN': {'lat': 'Yohaannisa', 'fid': 'ዮሃኒሳ', 'ch': 21},
    'ACT': {'lat': 'Hawaareta Oosuwa', 'fid': 'ሃዋሬታ ኦሱዋ', 'ch': 28},
    'ROM': {'lat': 'Roome', 'fid': 'ሮሜ', 'ch': 16},
    '1CO': {'lat': '1 Qoronttoosa', 'fid': '1 ቆሮንቶሳ', 'ch': 16},
    '2CO': {'lat': '2 Qoronttoosa', 'fid': '2 ቆሮንቶሳ', 'ch': 13},
    'GAL': {'lat': 'Galaatiya', 'fid': 'ጋላቲያ', 'ch': 6},
    'EPH': {'lat': 'Efesoona', 'fid': 'ኤፌሶና', 'ch': 6},
    'PHP': {'lat': 'Filphisiyuusa', 'fid': 'ፊልጲሲዩሳ', 'ch': 4},
    'COL': {'lat': 'Qolaasiyasa', 'fid': 'ቆላሲያሳ', 'ch': 4},
    '1TH': {'lat': '1 Teselonqe', 'fid': '1 ቴሴሎንቄ', 'ch': 5},
    '2TH': {'lat': '2 Teselonqe', 'fid': '2 ቴሴሎንቄ', 'ch': 3},
    '1TI': {'lat': '1 Ximotiyoosa', 'fid': '1 ፂሞቲዮሳ', 'ch': 6},
    '2TI': {'lat': '2 Ximotiyoosa', 'fid': '2 ፂሞቲዮሳ', 'ch': 4},
    'TIT': {'lat': 'Tito', 'fid': 'ቲቶ', 'ch': 3},
    'PHM': {'lat': 'Filmmoona', 'fid': 'ፊልሞና', 'ch': 1},
    'HEB': {'lat': 'Ibraawe', 'fid': 'ኢብራዌ', 'ch': 13},
    'JAS': {'lat': 'Yayqooba', 'fid': 'ያይቆባ', 'ch': 5},
    '1PE': {'lat': '1 Phexiroosa', 'fid': '1 ጴፂሮሳ', 'ch': 5},
    '2PE': {'lat': '2 Phexiroosa', 'fid': '2 ጴፂሮሳ', 'ch': 3},
    '1JN': {'lat': '1 Yohaannisa', 'fid': '1 ዮሃኒሳ', 'ch': 5},
    '2JN': {'lat': '2 Yohaannisa', 'fid': '2 ዮሃኒሳ', 'ch': 1},
    '3JN': {'lat': '3 Yohaannisa', 'fid': '3 ዮሃኒሳ', 'ch': 1},
    'JUD': {'lat': 'Yihuda', 'fid': 'ዪሁዳ', 'ch': 1},
    'REV': {'lat': 'Yohaannisa Qonccethaa', 'fid': 'ዮሃኒሳ ቆንጬꬃ', 'ch': 22},
  };

  String _selectedBook = 'MAT';
  int _selectedChapter = 1;
  List<VerseAudioClip> _verses = [];
  final Set<String> _bookmarkedVerses = <String>{};
  final ScrollController _scrollCtrl = ScrollController();

  @override
  void initState() {
    super.initState();
    _loadChapter();
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    GofathoSpeechService.instance.stop();
    super.dispose();
  }

  Future<void> _loadChapter() async {
    final book = _selectedBook;
    final chapter = _selectedChapter;
    GofathoSpeechService.instance.stop();
    final verses = await GofathoDatabaseService.instance.getChapterAudioClips(book, chapter);
    // Ignore a slow answer for a chapter the reader has already left.
    if (!mounted || book != _selectedBook || chapter != _selectedChapter) return;
    setState(() => _verses = verses);
    if (_scrollCtrl.hasClients) _scrollCtrl.jumpTo(0);
  }

  void _showNotice(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 3)));
  }

  Future<void> _readAloud(VerseAudioClip verse) async {
    final res = await GofathoSpeechService.instance.speakGofathoOrTrilingual(
      text: verse.gofathoLatin,
      speakingRate: 0.9,
    );
    if (mounted) _showNotice(res['user_notice'].toString());
  }

  Future<void> _copyVerse(VerseAudioClip verse) async {
    final reference = '$_selectedBook $_selectedChapter:${verse.verse}';
    await Clipboard.setData(ClipboardData(
      text: '[$reference]\n${verse.gofathoLatin}\n${verse.gofathoFidel}',
    ));
    if (mounted) _showNotice('Copied $reference');
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final maxChapters = (_ntBooks[_selectedBook]?['ch'] as int?) ?? 1;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
          child: Row(
            children: [
              Expanded(
                child: DropdownButton<String>(
                  value: _selectedBook,
                  isExpanded: true,
                  items: _ntBooks.entries.map((e) {
                    return DropdownMenuItem(
                      value: e.key,
                      child: Text('${e.value['lat']} (${e.value['fid']})', overflow: TextOverflow.ellipsis),
                    );
                  }).toList(),
                  onChanged: (v) {
                    if (v == null) return;
                    setState(() {
                      _selectedBook = v;
                      _selectedChapter = 1;
                    });
                    _loadChapter();
                  },
                ),
              ),
              const SizedBox(width: 10),
              DropdownButton<int>(
                value: _selectedChapter,
                items: List.generate(
                  maxChapters,
                  (i) => DropdownMenuItem(value: i + 1, child: Text('Ch. ${i + 1}')),
                ),
                onChanged: (v) {
                  if (v == null) return;
                  setState(() => _selectedChapter = v);
                  _loadChapter();
                },
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 4, 14, 6),
          child: Text(
            AudioBibleScreen.machineHelpNotice,
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView.builder(
            controller: _scrollCtrl,
            padding: const EdgeInsets.all(12),
            itemCount: _verses.length,
            itemBuilder: (ctx, idx) {
              final verse = _verses[idx];
              final key = '$_selectedBook.$_selectedChapter.${verse.verse}';
              return BibleVerseCard(
                verse: verse,
                bookmarked: _bookmarkedVerses.contains(key),
                onBookmark: () => setState(() {
                  if (!_bookmarkedVerses.remove(key)) _bookmarkedVerses.add(key);
                }),
                onCopy: () => _copyVerse(verse),
                onReadAloud: () => _readAloud(verse),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// One verse with its bookmark, copy and read-aloud buttons.
class BibleVerseCard extends StatelessWidget {
  final VerseAudioClip verse;
  final bool bookmarked;
  final VoidCallback onBookmark;
  final VoidCallback onCopy;
  final VoidCallback onReadAloud;

  const BibleVerseCard({
    super.key,
    required this.verse,
    required this.bookmarked,
    required this.onBookmark,
    required this.onCopy,
    required this.onReadAloud,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final amharic = AudioBibleScreen.amharicHelp(verse.amharicTranslation);
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 14,
                  backgroundColor: cs.primary,
                  child: Text(verse.verse, style: TextStyle(color: cs.onPrimary, fontSize: 11)),
                ),
                const Spacer(),
                IconButton(
                  tooltip: 'Bookmark Verse',
                  icon: Icon(bookmarked ? Icons.bookmark : Icons.bookmark_border, size: 19, color: cs.secondary),
                  onPressed: onBookmark,
                ),
                IconButton(
                  tooltip: 'Copy Verse',
                  icon: const Icon(Icons.copy_all_outlined, size: 18),
                  onPressed: onCopy,
                ),
                IconButton(
                  tooltip: "Read aloud with the phone's voice",
                  icon: const Icon(Icons.volume_up, size: 18),
                  onPressed: onReadAloud,
                ),
              ],
            ),
            const SizedBox(height: 4),
            SelectableText(verse.gofathoLatin, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
            const SizedBox(height: 4),
            SelectableText(verse.gofathoFidel, style: TextStyle(fontSize: 15, color: cs.primary)),
            if (verse.englishTranslation.isNotEmpty || amharic.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text('Word-by-word help', style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
              if (verse.englishTranslation.isNotEmpty)
                Text('EN: ${verse.englishTranslation}', style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
              if (amharic.isNotEmpty)
                Text('AM: $amharic', style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
            ],
          ],
        ),
      ),
    );
  }
}
