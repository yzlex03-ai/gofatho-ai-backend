import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../l10n/app_localizations.dart';
import '../models/answer_basis.dart';
import '../services/api_sync_service.dart';
import '../services/database_service.dart';
import '../services/g2p_transliterator.dart';
import '../services/online_problem.dart';
import '../services/speech_service.dart';
import '../widgets/answer_basis_label.dart';

class TranslatorScreen extends StatefulWidget {
  final GofathoLocalizations i18n;
  const TranslatorScreen({super.key, required this.i18n});

  @override
  State<TranslatorScreen> createState() => _TranslatorScreenState();
}

class _TranslatorScreenState extends State<TranslatorScreen> {
  final TextEditingController _inputCtrl = TextEditingController(
    text: 'Saro pe7adii?',
  );
  final GofathoApiSyncService _api = GofathoApiSyncService();
  final GofathoSpeechService _speech = GofathoSpeechService.instance;

  String _srcLang = 'gof_Latn';
  String _tgtLang = 'eng_Latn';
  bool _showFidelDualScript = true;
  bool _loading = false;
  int _requestId = 0;

  // The first phrase of the phrasebook, shown as an example.
  String _translatedText = 'Did you spend the night in peace? (Good morning)';
  String _fidelScript = GofathoG2PTransliterator.latinToFidel('Saro pe7adii?');
  AnswerBasis _basis = AnswerBasis.phrasebook;
  String _match = '';
  String _notice = '';
  List<Map<String, String>> _morphemes = [];
  List<Map<String, String>> _citations = [];
  Map<String, dynamic> _interlinearTiers = {};
  List<Map<String, dynamic>> _sovTokens = [];

  @override
  void initState() {
    super.initState();
    // The example above is built in, so nothing is translated until the user asks.
    // This only wakes the server (no text is sent), which can take 35 seconds.
    _api.checkCloudHealth();
  }

  @override
  void dispose() {
    _inputCtrl.dispose();
    super.dispose();
  }

  Future<void> _runTranslation() async {
    final txt = _inputCtrl.text.trim();
    if (txt.isEmpty) return;
    final requestId = ++_requestId;
    final srcLang = _srcLang;
    final tgtLang = _tgtLang;
    setState(() => _loading = true);
    final res = await _api.translate(text: txt, srcLang: srcLang, tgtLang: tgtLang);
    if (!mounted || requestId != _requestId) return;

    final basis = res['basis'] as AnswerBasis;
    // The grammar rules only make sense for Gofa.
    final gofaSentence = srcLang.startsWith('gof')
        ? txt
        : tgtLang.startsWith('gof') && basis != AnswerBasis.notFound
            ? res['translation'].toString()
            : '';
    setState(() {
      _translatedText = (res['translation'] ?? '').toString();
      _fidelScript = (res['fidel_script'] ?? '').toString();
      _basis = basis;
      _match = (res['match'] ?? '').toString();
      _notice = (res['notice'] ?? '').toString();
      _citations = res['citations'] as List<Map<String, String>>;
      _morphemes = GofathoG2PTransliterator.analyzeWordMorphemes(gofaSentence.split(RegExp(r'\s+')).first);
      _interlinearTiers = {};
      _sovTokens = [];
      _loading = false;
    });
    if (gofaSentence.isEmpty) return;

    // The translation is on screen already; the grammar can take longer.
    final sovRes = await _api.analyzeSentenceInterlinearSOV(gofaSentence);
    if (!mounted || requestId != _requestId) return;
    setState(() {
      _interlinearTiers = (sovRes['interlinear_tiers'] as Map<dynamic, dynamic>? ?? {})
          .map((k, v) => MapEntry(k.toString(), v.toString()));
      _sovTokens = (sovRes['tokens'] as List<dynamic>? ?? [])
          .whereType<Map>()
          .map((m) => m.map((k, v) => MapEntry(k.toString(), v)))
          .toList();
    });
  }

  Future<void> _speakTranslationAloud() async {
    final res = await _speech.speakGofathoOrTrilingual(
      text: _translatedText,
      langCode: _tgtLang,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text((res['user_notice'] ?? 'Audio guide ready').toString()),
        duration: const Duration(seconds: 4),
      ),
    );
  }

  Future<void> _copyTranslationToClipboard() async {
    final payload = [
      _translatedText,
      if (_showFidelDualScript && _fidelScript.isNotEmpty) 'Fidel: $_fidelScript',
      if (_basis.needsCare) '(${_basis.label})',
    ].join('\n');
    await Clipboard.setData(ClipboardData(text: payload));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Copied translation & Fidel script to clipboard')),
    );
  }

  void _showCitationDetailModal(Map<String, String> cit) {
    showModalBottomSheet(
      context: context,
      // Keeps the last line clear of Android's navigation bar.
      builder: (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.menu_book),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${cit['category'] ?? 'Source'} • ${cit['id'] ?? ''}',
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(cit['title'] ?? '', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
              const SizedBox(height: 6),
              Text(cit['excerpt'] ?? '', style: const TextStyle(fontSize: 13)),
              const Divider(height: 20),
              Text('Source: ${cit['source'] ?? 'Gofatho AI data'}',
                  style: const TextStyle(fontSize: 12, color: Colors.grey)),
            ],
          ),
        ),
      ),
    );
  }

  void _openSuggestModal() {
    final corrCtrl = TextEditingController(text: _basis == AnswerBasis.notFound ? '' : _translatedText);
    final noteCtrl = TextEditingController();
    String selectedWoreda = 'Sawula Town';

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      // Keeps the last line clear of Android's navigation bar.
      builder: (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.only(
            left: 20,
            right: 20,
            top: 20,
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Suggest a better translation',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: corrCtrl,
                maxLength: maxTextLength,
                buildCounter: countWhenNearlyFull,
                decoration: const InputDecoration(
                  labelText: 'Your translation',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: selectedWoreda,
                items: const [
                  DropdownMenuItem(value: 'Sawula Town', child: Text('Sawula Town')),
                  DropdownMenuItem(value: 'Bulqi (Geze Gofa)', child: Text('Bulqi (Geze Gofa)')),
                  DropdownMenuItem(value: 'Laha (Melekoza)', child: Text('Laha (Melekoza)')),
                  DropdownMenuItem(value: 'Beto (Zala)', child: Text('Beto (Zala)')),
                  DropdownMenuItem(value: 'Demba Gofa', child: Text('Demba Gofa')),
                  DropdownMenuItem(value: 'Oyda Woreda', child: Text('Oyda Woreda')),
                ],
                onChanged: (v) => selectedWoreda = v ?? 'Sawula Town',
                decoration: const InputDecoration(
                  labelText: 'Speaker Woreda / Dialect',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: noteCtrl,
                maxLength: maxTextLength,
                buildCounter: countWhenNearlyFull,
                decoration: const InputDecoration(
                  labelText: 'Linguistic / Cultural Note (Optional)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  icon: const Icon(Icons.check_circle_outline),
                  label: const Text('Save'),
                  onPressed: () async {
                    await GofathoDatabaseService.instance.insertFeedbackOffline(
                      sourceText: _inputCtrl.text.trim(),
                      sourceLang: _srcLang,
                      targetLang: _tgtLang,
                      initialAiOutput: _translatedText,
                      suggestedCorrection: corrCtrl.text.trim(),
                      fidelScript: GofathoG2PTransliterator.latinToFidel(corrCtrl.text.trim()),
                      woredaDialect: selectedWoreda,
                      contributorRole: 'App user',
                      domainCategory: 'Mobile Translator',
                      linguisticNote: noteCtrl.text.trim(),
                    );
                    if (ctx.mounted) Navigator.pop(ctx);
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Saved on this phone. Open Feedback to send it.')),
                      );
                    }
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Language Direction Selector Bar
        Card(
          elevation: 0,
          color: cs.surfaceContainerHighest,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                Expanded(
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: _srcLang,
                      isExpanded: true,
                      items: const [
                        DropdownMenuItem(value: 'gof_Latn', child: Text('Gofatho (Latin)')),
                        DropdownMenuItem(value: 'gof_Ethi', child: Text('Gofatho (Fidel ጎፋꬶ)')),
                        DropdownMenuItem(value: 'amh_Ethi', child: Text('Amharic (አማርኛ)')),
                        DropdownMenuItem(value: 'eng_Latn', child: Text('English')),
                      ],
                      onChanged: (v) {
                        if (v != null) setState(() => _srcLang = v);
                      },
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Swap Source and Target Languages',
                  icon: const Icon(Icons.swap_horiz),
                  onPressed: () {
                    setState(() {
                      final tmp = _srcLang;
                      _srcLang = _tgtLang;
                      _tgtLang = tmp;
                    });
                    _runTranslation();
                  },
                ),
                Expanded(
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: _tgtLang,
                      isExpanded: true,
                      items: const [
                        DropdownMenuItem(value: 'eng_Latn', child: Text('English')),
                        DropdownMenuItem(value: 'amh_Ethi', child: Text('Amharic (አማርኛ)')),
                        DropdownMenuItem(value: 'gof_Latn', child: Text('Gofatho (Latin)')),
                        DropdownMenuItem(value: 'gof_Ethi', child: Text('Gofatho (Fidel ጎፋꬶ)')),
                      ],
                      onChanged: (v) {
                        if (v != null) setState(() => _tgtLang = v);
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),

        // Source Input Box
        TextField(
          controller: _inputCtrl,
          maxLength: maxTextLength,
          buildCounter: countWhenNearlyFull,
          maxLines: 3,
          decoration: InputDecoration(
            labelText: 'Source Text (Preserves Glottal Stop 7 = /ʔ/)',
            border: const OutlineInputBorder(),
            suffixIcon: IconButton(
              tooltip: 'Clear Input',
              icon: const Icon(Icons.clear),
              onPressed: () => _inputCtrl.clear(),
            ),
          ),
        ),
        const SizedBox(height: 10),

        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                icon: _loading
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.translate),
                label: Text(widget.i18n.t('translate_btn')),
                onPressed: _loading ? null : _runTranslation,
              ),
            ),
            const SizedBox(width: 10),
            FilterChip(
              label: const Text('Dual-Script Fidel'),
              selected: _showFidelDualScript,
              onSelected: (v) => setState(() => _showFidelDualScript = v),
            ),
          ],
        ),
        if (_loading) ...[
          const SizedBox(height: 8),
          Text(
            'Translating. The first request can take up to 35 seconds.',
            style: TextStyle(fontSize: 12, color: cs.primary),
          ),
        ],
        const SizedBox(height: 16),

        // Output Card
        Card(
          elevation: 2,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  alignment: WrapAlignment.spaceBetween,
                  children: [
                    AnswerBasisLabel(_basis),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Copy Translation & Fidel Script',
                          icon: const Icon(Icons.copy_all_outlined),
                          onPressed: _copyTranslationToClipboard,
                        ),
                        IconButton(
                          tooltip: widget.i18n.t('speak_btn'),
                          icon: const Icon(Icons.volume_up),
                          onPressed: _speakTranslationAloud,
                        ),
                        IconButton(
                          tooltip: widget.i18n.t('suggest_btn'),
                          icon: const Icon(Icons.rate_review_outlined),
                          onPressed: _openSuggestModal,
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                SelectableText(
                  _translatedText,
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
                ),
                if (_match.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text('Found: $_match', style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
                ],
                OnlineProblemLine(_notice),
                if (_showFidelDualScript && _fidelScript.isNotEmpty) ...[
                  const Divider(height: 24),
                  Text(
                    'Gofatho Ethiopic Fidel (ኦራꬃ ጫቁዋ Transliteration):',
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(height: 4),
                  SelectableText(
                    _fidelScript,
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w500),
                  ),
                ],
                if (_citations.isNotEmpty) ...[
                  const Divider(height: 24),
                  Text(
                    'Related entries (tap to see the source):',
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: _citations
                        .map((cit) => ActionChip(
                              avatar: const Icon(Icons.menu_book, size: 15),
                              label: Text(
                                '${cit['id']} • ${cit['title']}',
                                style: const TextStyle(fontSize: 11),
                              ),
                              onPressed: () => _showCitationDetailModal(cit),
                            ))
                        .toList(),
                  ),
                ],
                if (_interlinearTiers.isNotEmpty) ...[
                  const Divider(height: 24),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Grammar breakdown, made by a program:',
                          style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant, fontWeight: FontWeight.w600),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Copy 4-Tier Interlinear Gloss',
                        icon: const Icon(Icons.copy, size: 16),
                        onPressed: () async {
                          final igtCopy = 'Tier 1 (Surface): ${_interlinearTiers['tier_1_surface_latin'] ?? ''}\n'
                              'Tier 2 (Fidel): ${_interlinearTiers['tier_2_surface_fidel'] ?? ''}\n'
                              'Tier 3 (Morphemes): ${_interlinearTiers['tier_3_morpheme_break'] ?? ''}\n'
                              'Tier 4 (Leipzig): ${_interlinearTiers['tier_4_leipzig_gloss'] ?? ''}';
                          await Clipboard.setData(ClipboardData(text: igtCopy));
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Copied 4-Tier Interlinear Gloss to clipboard')),
                          );
                        },
                      ),
                    ],
                  ),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SelectableText('1. Surface: ${_interlinearTiers['tier_1_surface_latin'] ?? ''}',
                            style: const TextStyle(fontFamily: 'monospace', fontSize: 12, fontWeight: FontWeight.w600)),
                        SelectableText('2. Fidel:   ${_interlinearTiers['tier_2_surface_fidel'] ?? ''}',
                            style: TextStyle(fontSize: 12, color: cs.primary)),
                        SelectableText('3. Morphs:  ${_interlinearTiers['tier_3_morpheme_break'] ?? ''}',
                            style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
                        SelectableText('4. Leipzig: ${_interlinearTiers['tier_4_leipzig_gloss'] ?? ''}',
                            style: TextStyle(fontFamily: 'monospace', fontSize: 12, color: cs.tertiary)),
                      ],
                    ),
                  ),
                  if (_sovTokens.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: _sovTokens
                          .map((tok) => ActionChip(
                                avatar: const Icon(Icons.account_tree_outlined, size: 14),
                                label: Text(
                                  '${tok['surface']} [${(tok['sov_role'] ?? '').toString().split(' ').first}] • ${tok['leipzig_gloss']}',
                                  style: const TextStyle(fontSize: 11),
                                ),
                                onPressed: () => _speech.speakGofathoOrTrilingual(
                                  text: (tok['surface'] ?? '').toString(),
                                  langCode: 'gof_Latn',
                                ),
                              ))
                          .toList(),
                    ),
                  ],
                ],
                if (_morphemes.isNotEmpty) ...[
                  const Divider(height: 24),
                  Text(
                    'Parts of the first word, found by rule:',
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: _morphemes
                        .map((m) => Chip(
                              label: Text('${m['morpheme']} • ${m['gloss']}'),
                              visualDensity: VisualDensity.compact,
                            ))
                        .toList(),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}
