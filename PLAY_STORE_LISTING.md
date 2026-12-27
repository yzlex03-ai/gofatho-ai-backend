# Google Play listing for Gofatho AI (draft)

Describe only what the released app does. When a feature changes, change this file in the same pull request.

## Before submitting

- [ ] Written permission for the New Testament text, the dissertation data and the textbook material. Remove whatever is not permitted, from the app and from this listing.
- [ ] Developer name and contact address in `PRIVACY_POLICY.md`, and the policy on a public web address.
- [ ] A release signing key, stored as repository secrets.
- [ ] The Android target level that Google Play currently requires. The app targets 34 today.
- [ ] A fluent speaker has checked the Amharic text below and written the Gofa text.
- [ ] Screenshots from the version being submitted.

## App details

| Field | Text |
|---|---|
| App name (30 characters at most) | `Gofatho AI: Gofa Translator` |
| Package | `et.gofazone.gofatho_ai` |
| Category | Education |
| Contains ads | No |
| In-app purchases | No |
| Oldest Android version | 5.0 (API 21) |

The version number is in `flutter_app/pubspec.yaml`.

## Short description (80 characters at most)

`Gofa dictionary, phrases, grammar and translator. Much of it works offline.`

## Full description

### English

Gofatho AI helps you read, learn and look up Gofa (Gofatho), the language of the Gofa Zone in South Ethiopia.

Works offline:
- Dictionary with 1,519 Gofa–English entries, some also in Amharic
- 120 everyday phrases in Gofa, Amharic and English, for greetings, the market, the clinic, farming, school, travel, family and public offices
- Sentences and exercises from Grade 8 to 10
- Word forms, analysed sentences and pairs of words that differ only in a long consonant
- Gofa in Latin and Fidel letters, with a tool to change one into the other
- The New Testament in Gofa

With internet:
- A translator between Gofa, Amharic and English
- An AI chat for questions about words, phrases and grammar
- Send a better translation when you know one

Good to know:
- AI translations contain mistakes. Check anything important with a fluent speaker.
- Every answer says how it was made: from the phrasebook or dictionary, word by word by a program, or by AI.
- Textbook sentences and Bible verses have word-by-word help in English and Amharic, made by a program. It is not a full translation.
- "Read aloud" uses your phone's own voice, which does not know Gofa.

### Amharic (needs a check by a fluent speaker)

ጎፋቶ ኤአይ (Goofatho Doona) የጎፋኛ-አማርኛ-እንግሊዝኛ ተርጓሚ፣ መዝገበ ቃላት እና የዕለት ተዕለት የንግግር መመሪያ መተግበሪያ ነው።

### Gofa

To be written by a fluent speaker. The earlier text was removed because it promised audio and gave wrong numbers.

## Data safety form

These answers match what the app does as of 25 December 2026. Read Google's definitions again when filling in the form.

| Question | Answer |
|---|---|
| Does the app collect or share user data? | Yes |
| Text typed in the translator and chat (*Other user-generated content*) | Collected to make the app work, not stored in the server's database. Passed to Google's Gemini API to write the answer. |
| Translation suggestions (*Other user-generated content*) | Collected, optional, stored on the server |
| Voice or sound recordings | Not collected |
| Location, contacts, files, photos, device identifiers | Not collected |
| Is data encrypted in transit? | Yes |
| Can users ask for their data to be deleted? | Only once a contact address is in the privacy policy |
| Is an account needed? | No |
