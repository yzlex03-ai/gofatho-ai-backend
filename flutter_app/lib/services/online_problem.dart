import 'dart:async';

/// The longest text the app sends. Keep it equal to MAX_MESSAGE_CHARS and
/// MAX_NOTE_CHARS in backend/request_safety.py.
const int maxTextLength = 2000;

/// Why an online service gave no answer, as one sentence for the user.
///
/// Pass [status] when it answered with something other than 200, or [error] when
/// the request failed. Neither ever shows the user a code or an address.
String serverProblem({int? status, Object? error}) {
  if (error is TimeoutException) return 'The server took too long to answer.';
  if (error is FormatException || error is TypeError) return 'The server sent an answer the app could not read.';
  if (error != null) return 'The server could not be reached.';
  return switch (status) {
    429 => 'The server has reached its limit of requests for now. Try again later.',
    413 || 422 => 'The server did not accept this text. A shorter one may work.',
    _ => 'The server has a problem right now.',
  };
}

/// The same for Google Gemini, when the user entered their own key.
String geminiProblem({int? status, Object? error}) {
  if (error is TimeoutException) return 'Gemini took too long to answer.';
  if (error is FormatException || error is TypeError) return 'Gemini sent an answer the app could not read.';
  if (error != null) return 'Gemini could not be reached.';
  return switch (status) {
    400 || 401 || 403 => 'Gemini did not accept the request. Check your Gemini key in the settings.',
    429 => 'Your Gemini key has reached its limit for now.',
    200 => 'Gemini gave no answer to this.',
    _ => 'Gemini has a problem right now.',
  };
}
