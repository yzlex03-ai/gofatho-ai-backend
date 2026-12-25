import 'package:flutter/services.dart';
import 'g2p_transliterator.dart';

/// Reads text aloud with the phone's own text-to-speech voices.
///
/// There is no recorded Gofa audio and no Gofa voice model in the app. Gofa text
/// is turned into Latin letters and read by the phone's English voice, so the
/// result is only a rough guide to the sounds, and every message says so.
/// Everything happens on the phone: no text is sent anywhere to be read aloud.
class GofathoSpeechService {
  static final GofathoSpeechService instance = GofathoSpeechService._internal();
  factory GofathoSpeechService() => instance;
  GofathoSpeechService._internal();

  static const MethodChannel _speechChannel = MethodChannel('et.gofazone.gofatho_ai/speech');

  static const String gofaNotice =
      "Read by your phone's English voice, so the Gofa sounds are only approximate.";

  /// Lower-case Gofa Latin with '7' for the glottal stop, whichever script came in.
  String preparePhonemicInput(String text) {
    final raw = text.trim();
    if (raw.isEmpty) return '';
    final isEthiopic = raw.runes.any((r) => (r >= 0x1200 && r <= 0x137F) || (r >= 0xAB00 && r <= 0xAB2F));
    final latin = isEthiopic ? GofathoG2PTransliterator.fidelToLatin(raw) : raw;
    return latin.toLowerCase().replaceAll('ʔ', '7').trim();
  }

  /// The phone voice to ask for, given one of the app's language codes.
  static String voiceLocaleFor(String langCode) => langCode.startsWith('amh') ? 'am-ET' : 'en-US';

  /// Speaks [text] and returns whether it was spoken plus a notice for the user.
  Future<Map<String, dynamic>> speakGofathoOrTrilingual({
    required String text,
    String langCode = 'gof_Latn',
    double speakingRate = 0.92,
  }) async {
    final cleanText = text.trim();
    if (cleanText.isEmpty) {
      return {
        'spoken': false,
        'status': 'empty_input',
        'user_notice': 'There is no text to read aloud.',
      };
    }

    final isGofa = langCode.startsWith('gof');
    // An apostrophe makes the English voice pause briefly where Gofa has a glottal stop.
    final spokenText =
        isGofa ? preparePhonemicInput(cleanText).replaceAll('77', "'").replaceAll('7', "'") : cleanText;

    String status = 'tts_unavailable';
    bool spoken = false;
    try {
      final res = await _speechChannel.invokeMapMethod<String, dynamic>('speakText', {
        'text': spokenText,
        'locale': voiceLocaleFor(langCode),
        'rate': speakingRate,
      });
      spoken = res?['spoken'] == true;
      status = (res?['status'] ?? status).toString();
    } on PlatformException {
      status = 'tts_error';
    } on MissingPluginException {
      status = 'tts_unavailable';
    }

    String notice;
    if (spoken) {
      notice = isGofa ? gofaNotice : 'Reading aloud with your phone\'s voice.';
    } else if (status == 'voice_not_installed') {
      notice = langCode.startsWith('amh')
          ? 'Your phone has no Amharic voice installed, so this text can\'t be read aloud.'
          : 'Your phone has no English voice installed, so this text can\'t be read aloud.';
    } else {
      notice = 'Text-to-speech isn\'t available on this phone.';
    }
    return {'spoken': spoken, 'status': status, 'user_notice': notice};
  }

  Future<void> stop() async {
    try {
      await _speechChannel.invokeMethod('stopSpeech');
    } on PlatformException {
      // Nothing was playing.
    } on MissingPluginException {
      // No text-to-speech on this platform.
    }
  }
}
