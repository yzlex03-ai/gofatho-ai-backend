import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gofatho_ai/services/online_problem.dart';
import 'package:gofatho_ai/widgets/answer_basis_label.dart';
import 'package:http/http.dart' as http;

void main() {
  test('each way the server can fail has its own plain sentence', () {
    final sentences = [
      serverProblem(error: http.ClientException('Failed host lookup: secret.example')),
      serverProblem(error: TimeoutException('x')),
      serverProblem(error: const FormatException('x')),
      serverProblem(status: 429),
      serverProblem(status: 422),
      serverProblem(status: 503),
    ];
    expect(sentences.toSet(), hasLength(sentences.length));
    expect(sentences.first, 'The server could not be reached.');
    expect(sentences.join(' '), isNot(contains('secret.example')));
    expect(sentences.join(' '), isNot(matches(RegExp(r'\d'))));
    expect(serverProblem(status: 413), serverProblem(status: 422));
  });

  test('a refused Gemini key is told apart from a used-up one and from no internet', () {
    expect(geminiProblem(status: 403), contains('Check your Gemini key'));
    expect(geminiProblem(status: 429), contains('limit'));
    expect(geminiProblem(error: http.ClientException('x')), 'Gemini could not be reached.');
    expect(geminiProblem(status: 200), contains('no answer'));
  });

  test('the app and the server allow the same length', () {
    final server = File('../backend/request_safety.py').readAsStringSync();
    expect(server, contains(RegExp('MAX_MESSAGE_CHARS = 2_000\\b')));
    expect(server, contains(RegExp('MAX_NOTE_CHARS = 2_000\\b')));
    expect(maxTextLength, 2000);
  });

  testWidgets('the reason is shown when there is one, and takes no space otherwise', (tester) async {
    Widget app(String text) => MaterialApp(home: Scaffold(body: OnlineProblemLine(text)));
    await tester.pumpWidget(app('The server could not be reached.'));
    expect(find.text('The server could not be reached.'), findsOneWidget);
    await tester.pumpWidget(app(''));
    expect(find.byType(Icon), findsNothing);
  });

  testWidgets('a text box stops at the limit and counts only when nearly full', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: TextField(maxLength: 20, buildCounter: countWhenNearlyFull)),
    ));
    await tester.enterText(find.byType(TextField), 'a' * 10);
    await tester.pump();
    expect(find.text('10 of 20'), findsNothing);
    await tester.enterText(find.byType(TextField), 'a' * 30);
    await tester.pump();
    expect(find.text('20 of 20'), findsOneWidget);
  });
}
