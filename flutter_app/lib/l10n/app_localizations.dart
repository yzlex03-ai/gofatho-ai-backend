/// Interface text in Gofa (Goofatho Doona), Amharic and English.
/// Tailored for Gofa Zone users across Sawula, Bulqi, Laha, Beto, Melo Koza, Demba Gofa, Zala & Oyda.
class GofathoLocalizations {
  final String localeCode; // 'gof', 'am', or 'en'

  const GofathoLocalizations(this.localeCode);

  static const Map<String, Map<String, String>> _strings = {
    'gof': {
      'app_title': 'Gofatho AI — Goofatho Doona',
      'app_subtitle': 'Birshshethaa, Qaala-Maxaafaa, Geeshsha Maxaafa',
      'tab_translator': 'Birshshethaa',
      'tab_dictionary': 'Qaala-Maxaafaa',
      'tab_bible': 'Geeshsha Maxaafa',
      'tab_assistant': 'Gofa AI Chat',
      'tab_quiz_fst': 'FST & Meeze',
      'tab_feedback': 'Suure Qaala',
      'translate_btn': 'Birshsha (Translate)',
      'suggest_btn': 'Suure Birshshethaa Gujja',
      'speak_btn': 'Cenggurssaan Nabbaba',
      'sync_btn': 'Cloud Sync Ootha',
    },
    'am': {
      'app_title': 'ጎፋቶ ኤአይ — Goofatho Doona',
      'app_subtitle': 'የጎፋኛ-አማርኛ-እንግሊዝኛ ተርጓሚ፣ መዝገበ ቃላትና ሰዋሰው',
      'tab_translator': 'ተርጓሚ',
      'tab_dictionary': 'መዝገበ ቃላት',
      'tab_bible': 'መጽሐፍ ቅዱስ',
      'tab_assistant': 'ጎፋ ኤአይ ረዳት',
      'tab_quiz_fst': 'ሰዋሰውና ፈተና',
      'tab_feedback': 'ትርጉም አስተካክል',
      'translate_btn': 'ተርጉም (Translate)',
      'suggest_btn': 'የተሻለ ትርጉም ጠቁም',
      'speak_btn': 'በድምፅ አንብብ',
      'sync_btn': 'ከደመና ጋር አመሳክር (Sync)',
    },
    'en': {
      'app_title': 'Gofatho AI — Goofatho Doona',
      'app_subtitle': 'Gofa translator, dictionary and grammar',
      'tab_translator': 'Translator',
      'tab_dictionary': 'Dictionary',
      'tab_bible': 'Bible',
      'tab_assistant': 'AI chat',
      'tab_quiz_fst': 'Grammar',
      'tab_feedback': 'Feedback',
      'translate_btn': 'Translate & Gloss',
      'suggest_btn': 'Suggest Better Translation',
      'speak_btn': 'Read Aloud',
      'sync_btn': 'Sync Corrections to Cloud',
    },
  };

  String t(String key) {
    return _strings[localeCode]?[key] ?? _strings['en']![key] ?? key;
  }
}
