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
- The `/api/v1/asr` endpoint returns a fixed sample sentence and `/api/v1/tts` returns text only. Neither handles sound.

## About the data

The data comes from three sources, and **permission to republish them has not been recorded yet**. Get it before any public release.

- Sellassie Cheru (2015), Addis Ababa University doctoral dissertation: the dictionary, the analysed sentences and many phrases.
- Grade 8, 9 and 10 Gofatho student textbooks (2015 E.C.): the exercises and most phrases.
- The Gofa New Testament text.

Of the 2,072 phrasebook rows, the first 120 are everyday phrases with full Amharic and English translations. Most of the others are textbook or fieldwork sentences whose English and Amharic were made by a program, word by word. The English and Amharic lines under Bible verses were made the same way. They help a reader follow the Gofa text but they are not translations. A fluent speaker has not yet reviewed the data.

## Repository layout

- `flutter_app/`: the Android app (Flutter). Screens are in `lib/screens/`, the database and server clients in `lib/services/`, interface text in `lib/l10n/`.
- `backend/`: the FastAPI server (`fastapi_rag_server.py`) and its tests. It also holds scripts for training speech and translation models, whose results are not used by the app.
- `data/`: the SQLite database and its JSON sources. The build copies the database into the app.
- `phase10_deep_expansion/`: textbook and dissertation extracts.
- [`README_CLOUD_DEPLOY.md`](README_CLOUD_DEPLOY.md): how to put the server online, and its request limits.
- [`PRIVACY_POLICY.md`](PRIVACY_POLICY.md) and [`PLAY_STORE_LISTING.md`](PLAY_STORE_LISTING.md): drafts for the Google Play release.

## Build and test

Every pull request runs two workflows:

- **Build Gofatho AI Android APK & Google Play AAB** checks and tests the app, then builds it. To try the app, open the finished run under **Actions**, download the APK archive and install `app-arm64-v8a-release.apk`.
- **Test the server** runs the server tests against the shipped database and against a small one built from the JSON files.

To run them on your own computer:

```bash
# The app (Flutter 3.24.3)
cd flutter_app
flutter pub get
flutter analyze --no-fatal-infos
flutter test

# The server (Python 3.11)
cd backend
pip install -r requirements.txt httpx
python -m unittest test_gofatho_backend_baseline test_rate_limits
```

Without a signing key in the repository's secrets, the build signs the app with a debug key. Google Play does not accept that build, and a phone that has it installed must remove it before installing the Play version.
