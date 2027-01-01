# Gofatho AI

An Android app and a small server for the Gofa language (Gofatho, ISO 639-3 `gof`), spoken in the Gofa Zone, South Ethiopia. The app works offline from a bundled database. With internet it can also translate and chat through the server, or directly through Google Gemini with the user's own key.

The project is still in development and has not been published on Google Play.

## What the app does today

| Tab | What it does | Works offline |
|---|---|---|
| Translator | Gofa (Latin or Fidel letters), Amharic and English. Offline it only looks up matching phrases and dictionary entries. | Partly |
| Dictionary | 1,519 Gofa–English entries, 288 of them also in Amharic; phrases; Grade 8–10 textbook exercises; 75 gemination pairs | Yes |
| Bible | New Testament reader: 27 books, 260 chapters, 7,931 verses in Gofa Latin and Fidel letters | Yes |
| AI chat | Questions about Gofa words, phrases, grammar and culture | Partly |
| Grammar | 3,480 generated word forms, 615 analysed sentences, a short quiz, related languages, a Latin-to-Fidel writer | Yes |
| Feedback | Suggest a better translation and send it to the server | Saving only |

"Read aloud" uses the phone's own voices. No phone has a Gofa voice, so Gofa is read by the English voice and the sounds are only approximate.

## What it does not do

- It does not record or recognise speech, and does not ask for the microphone.
- It has no Bible recordings and no Gofa speech model. `flutter_app/assets/models/model.int8.onnx` is a 34 KB placeholder that the app does not include or use.
- The `/api/v1/asr` endpoint answers that speech to text is not available, and `/api/v1/tts` returns text only. Neither handles sound.

## About the data

The data comes from three sources, and **permission to republish them has not been recorded yet**. Get it before any public release.

- Sellassie Cheru (2015), Addis Ababa University doctoral dissertation: the dictionary, the analysed sentences and many phrases.
- Grade 8, 9 and 10 Gofatho student textbooks (2015 E.C.): the exercises and most phrases.
- The Gofa New Testament text.

Not every translation is a full one. Of the 2,072 phrasebook rows, 1,304 textbook sentences have English made by a program, word by word, and 1,885 rows have Amharic that is mostly the Gofa sentence in Fidel letters. The 1,305 textbook exercises and all Bible verses are the same in both languages. The 3,480 word forms and 80 of the example sentences were made by a program too. A fluent speaker has not yet reviewed the data.

The app says this next to the text: every translation and chat answer carries a label with how it was made, and word-by-word lines are named as such. The labels are in `flutter_app/lib/models/answer_basis.dart`, and `backend/test_data_labels.py` checks the rules behind them against the database.

## Repository layout

- `flutter_app/`: the Android app (Flutter). Screens are in `lib/screens/`, the database and server clients in `lib/services/`, interface text in `lib/l10n/`.
- `backend/`: the FastAPI server (`fastapi_rag_server.py`) and its tests. It also holds scripts for training speech and translation models, whose results are not used by the app.
- `data/`: the SQLite database and its JSON sources. The build copies the database into the app. After changing it, copy it to `flutter_app/assets/` and set `bundledDataVersion` in `flutter_app/lib/services/bundled_database.dart`, so that people who already have the app get the new data. `backend/test_data_labels.py` fails until both are done, and names the value.
- `phase10_deep_expansion/`: textbook and dissertation extracts.
- [`README_CLOUD_DEPLOY.md`](README_CLOUD_DEPLOY.md): how to put the server online, and its request limits.
- [`PRIVACY_POLICY.md`](PRIVACY_POLICY.md) and [`PLAY_STORE_LISTING.md`](PLAY_STORE_LISTING.md): drafts for the Google Play release.

## Build and test

Every pull request runs two workflows:

- **Build Gofatho AI Android APK & Google Play AAB** checks and tests the app, builds it, and starts it on emulators with Android 7 and Android 16. Pictures of every tab are kept with the run. To try the app, open the finished run under **Actions**, download the APK archive and install `app-arm64-v8a-release.apk`.
- **Test the server** runs the server tests against the shipped database and against a small one built from the JSON files.

To run them on your own computer:

```bash
# The app (Flutter 3.50.4)
cd flutter_app
flutter pub get
flutter analyze --no-fatal-infos
flutter test

# The server (Python 3.11)
cd backend
pip install -r requirements.txt httpx
python -m unittest test_gofatho_backend_baseline test_rate_limits test_request_safety test_data_labels test_version
```

## Releasing a new version

The version is the `version:` line in `flutter_app/pubspec.yaml`, for example `1.2.3+45`: the version people see, then a build number. Google Play accepts an update only with a higher build number than every one before it. Set the first part in `backend/server_version.py` too. Android, iOS, the server and the names of the downloads all read it from there, and the checks fail if the two differ or the number is repeated elsewhere.

The app runs on Android 7.0 and newer, and is built for Android 16 (`targetSdk` in `flutter_app/android/app/build.gradle`). Google Play asks for a newer one every August and refuses updates without it: see [the current rule](https://developer.android.com/google/play/requirements/target-sdk).

Without a signing key in the repository's secrets, the build signs the app with a debug key. Google Play does not accept that build, and a phone that has it installed must remove it before installing the Play version.
