import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gofatho_ai/l10n/app_localizations.dart';
import 'package:gofatho_ai/models/gofatho_models.dart';
import 'package:gofatho_ai/screens/audio_bible_screen.dart';
import 'package:gofatho_ai/screens/voice_assistant_screen.dart';
import 'package:gofatho_ai/services/api_sync_service.dart';
import 'package:gofatho_ai/services/speech_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Keeps the app from asking for, sending or promising more than it really does.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('et.gofazone.gofatho_ai/speech');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  group('Android and iOS settings', () {
    test('Android asks only for the internet and refuses unencrypted traffic', () {
      final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      final permissions = RegExp(r'uses-permission android:name="([^"]+)"')
          .allMatches(manifest)
          .map((m) => m.group(1))
          .toList();
      expect(permissions, ['android.permission.INTERNET']);
      expect(manifest, contains('android:usesCleartextTraffic="false"'));
    });

    test('iOS does not ask for the microphone or background audio', () {
      final plist = File('ios/Runner/Info.plist').readAsStringSync();
      expect(plist, isNot(contains('NSMicrophoneUsageDescription')));
      expect(plist, isNot(contains('UIBackgroundModes')));
    });
  });

  group('Read aloud', () {
    Future<Map<String, dynamic>> speak(
      Map<String, dynamic> phoneAnswer, {
      required String text,
      required String langCode,
      List<Map<dynamic, dynamic>>? calls,
      List<http.BaseRequest>? requests,
    }) {
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls?.add(call.arguments as Map<dynamic, dynamic>);
        return phoneAnswer;
      });
      return http.runWithClient(
        () => GofathoSpeechService.instance.speakGofathoOrTrilingual(text: text, langCode: langCode),
        () => MockClient((request) async {
          requests?.add(request);
          return http.Response('{}', 200);
        }),
      );
    }

    test('Gofa Fidel is read as Latin letters by the English voice, and nothing is sent', () async {
      final calls = <Map<dynamic, dynamic>>[];
      final requests = <http.BaseRequest>[];
      final res = await speak(
        {'spoken': true, 'status': 'spoken_android_tts'},
        text: 'ሳሮ',
        langCode: 'gof_Ethi',
        calls: calls,
        requests: requests,
      );
      expect(calls.single['text'], 'saro');
      expect(calls.single['locale'], 'en-US');
      expect(res['spoken'], isTrue);
      expect(res['user_notice'], GofathoSpeechService.gofaNotice);
      expect(requests, isEmpty);
    });

    test('Amharic needs an Amharic voice and says so when there is none', () async {
      final calls = <Map<dynamic, dynamic>>[];
      final res = await speak(
        {'spoken': false, 'status': 'voice_not_installed'},
        text: 'ሰላም',
        langCode: 'amh_Ethi',
        calls: calls,
      );
      expect(calls.single['text'], 'ሰላም');
      expect(calls.single['locale'], 'am-ET');
      expect(res['spoken'], isFalse);
      expect(res['user_notice'], contains('no Amharic voice'));
    });

    test('says so when the phone has no text-to-speech', () async {
      final res = await GofathoSpeechService.instance.speakGofathoOrTrilingual(text: 'Saro');
      expect(res['spoken'], isFalse);
      expect(res['user_notice'], contains("isn't available"));
    });
  });

  group('Server address', () {
    test('accepts https only', () {
      expect(GofathoApiSyncService.normalizeServerUrl(' https://example.org/ '), 'https://example.org');
      expect(GofathoApiSyncService.normalizeServerUrl('http://example.org'), isNull);
      expect(GofathoApiSyncService.normalizeServerUrl('example.org'), isNull);
      expect(GofathoApiSyncService.normalizeServerUrl(''), isNull);
    });
  });

  group('Interface', () {
    test('names every tab in all three languages, without speech or audio claims', () {
      const keys = [
        'app_title', 'app_subtitle', 'tab_translator', 'tab_dictionary', 'tab_bible', 'tab_assistant',
        'tab_quiz_fst', 'tab_feedback', 'translate_btn', 'suggest_btn', 'speak_btn', 'sync_btn',
      ];
      for (final locale in ['gof', 'am', 'en']) {
        for (final key in keys) {
          final text = GofathoLocalizations(locale).t(key);
          expect(text, isNot(key), reason: '$locale has no text for $key');
          expect(text, isNot(matches(RegExp('Sherpa|ONNX|MMS|Audio|Voice', caseSensitive: false))));
        }
      }
    });

    testWidgets('the chat screen has no microphone button', (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: VoiceAssistantScreen(i18n: GofathoLocalizations('en'))),
      ));
      for (final icon in [Icons.mic, Icons.mic_none, Icons.mic_external_on]) {
        expect(find.byIcon(icon), findsNothing);
      }
      expect(find.byIcon(Icons.send), findsOneWidget);
      expect(find.textContaining('Gofatho AI server'), findsOneWidget);
    });

    testWidgets('the settings dialog refuses an unencrypted server address', (tester) async {
      final api = GofathoApiSyncService.instance;
      final before = api.baseUrl;
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: VoiceAssistantScreen(i18n: GofathoLocalizations('en'))),
      ));
      await tester.tap(find.text('AI Settings'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Server address (https)'), 'http://example.org');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('Enter an address that starts with https://'), findsOneWidget);
      expect(api.baseUrl, before);
    });

    testWidgets('a Bible verse labels its English and Amharic as word-by-word help', (tester) async {
      var readAloud = 0;
      final verse = VerseAudioClip.fromMap({
        'verse': '3',
        'gofatho_latin': 'Saro',
        'gofatho_fidel': 'ሳሮ',
        'english_translation': 'peace',
        'amharic_translation': 'ሳሮ [ሰላም]',
      });
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: BibleVerseCard(
            verse: verse,
            bookmarked: false,
            onBookmark: () {},
            onCopy: () {},
            onReadAloud: () => readAloud++,
          ),
        ),
      ));
      expect(find.text('Word-by-word help'), findsOneWidget);
      expect(find.text('EN: peace'), findsOneWidget);
      expect(find.text('AM: ሰላም'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.volume_up));
      expect(readAloud, 1);
    });

    test('Amharic help drops the repeated Gofa text', () {
      expect(AudioBibleScreen.amharicHelp('ሳሮ ሳሮ [ሰላም ለ Kiristtoosa] '), 'ሰላም ለ Kiristtoosa');
      expect(AudioBibleScreen.amharicHelp('ሰላም'), 'ሰላም');
    });
  });
}
