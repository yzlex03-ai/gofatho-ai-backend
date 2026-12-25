#!/usr/bin/env python3
"""
Gofatho AI — Phase 7A: Camera Photo & Printed Document OCR Translator
=====================================================================
Combines:
  1. Multimodal Gemini 2.5 Flash Vision (`gemini-2.5-flash` with inline `image/jpeg` / `image/png`)
     for high-accuracy printed/handwritten Gofatho Latin, Ethiopic Extended-A Fidel, and Amharic OCR.
  2. Deterministic On-Device/Local SQLite Morphological Root & Suffix Glossing (`1,334` lexicon roots,
     `2,072` phrases, `75` gemination minimal pairs) so every scanned word is verified against
     Sellassie Cheru (2015) and the SNNPR Grade 8–10 Goofatho Doona textbooks.
"""

import json
import sqlite3
import urllib.request
from typing import Dict, Any, Optional

from morphological_analyzer import GofathoMorphologicalAnalyzer, GofathoScriptTransliterator
import supplementary_tables


class GofathoOcrVisionPipeline:
    def __init__(self, db_path: str):
        self.db_path = db_path
        self.analyzer = GofathoMorphologicalAnalyzer(db_path)
        self.translit = GofathoScriptTransliterator()

    def analyze_extracted_text(self, extracted_text: str) -> Dict[str, Any]:
        clean = extracted_text.strip()
        is_eth = self.translit.is_ethiopic(clean)
        gof_lat = self.translit.fidel_to_latin(clean) if is_eth else clean
        gof_fid = clean if is_eth else self.translit.latin_to_fidel(clean)
        morph_tokens = self.analyzer.analyze_sentence(gof_lat)

        doc_hit = None
        try:
            conn = sqlite3.connect(self.db_path)
            if clean:
                # Same match as the old SQL LIKE: substring, case-insensitive.
                raw_key, lat_key = clean[:35].lower(), gof_lat[:35].lower()
                doc_hit = next(
                    (
                        d for d in supplementary_tables.fetch_rows(conn, "ocr_sample_documents")
                        if raw_key in (d.get("raw_ocr_text") or "").lower()
                        or lat_key in (d.get("normalized_gof_latin") or "").lower()
                    ),
                    None,
                )
            conn.close()
        except sqlite3.OperationalError:
            doc_hit = None

        if doc_hit:
            amh_out = doc_hit["amharic_translation"]
            eng_out = doc_hit["english_translation"]
            notes_out = doc_hit["morphological_notes"]
        else:
            en_glosses = [m.get("english_gloss") or m["surface"] for m in morph_tokens]
            am_glosses = [m.get("amharic_gloss") or m["surface"] for m in morph_tokens]
            eng_out = " ".join(en_glosses)
            amh_out = " ".join(am_glosses)
            notes_out = "; ".join(
                f"{m['surface']} -> root '{m['root']}'" for m in morph_tokens[:8]
            )

        return {
            "raw_ocr_text": clean,
            "detected_script": "Gofatho Ethiopic Fidel" if is_eth else "Gofatho Latin",
            "normalized_gofatho_latin": gof_lat,
            "normalized_gofatho_fidel": gof_fid,
            "amharic_translation": amh_out,
            "english_translation": eng_out,
            "morphological_notes": notes_out,
            "word_by_word_gloss": morph_tokens,
        }

    def ocr_and_translate_image_base64(
        self,
        image_base64: str,
        mime_type: str = "image/jpeg",
        gemini_api_key: Optional[str] = None,
    ) -> Optional[Dict[str, Any]]:
        """Reads a photo with Gemini. Returns None when the photo could not be read."""
        if gemini_api_key and len(gemini_api_key.strip()) >= 10 and image_base64:
            url = f"https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent?key={gemini_api_key.strip()}"
            prompt = (
                "Extract the exact printed or handwritten text from this image (preserving Gofatho Latin "
                "glottal stops '7' and geminated double consonants, or Ethiopic Extended-A Fidel characters), "
                "and return JSON with keys: raw_ocr_text, normalized_gofatho_latin, normalized_gofatho_fidel, "
                "amharic_translation, english_translation, morphological_notes."
            )
            payload = {
                "contents": [
                    {
                        "role": "user",
                        "parts": [
                            {"text": prompt},
                            {"inlineData": {"mimeType": mime_type, "data": image_base64}},
                        ],
                    }
                ],
                "generationConfig": {"temperature": 0.1, "responseMimeType": "application/json"},
            }
            req = urllib.request.Request(
                url,
                data=json.dumps(payload).encode("utf-8"),
                headers={"Content-Type": "application/json"},
                method="POST",
            )
            try:
                with urllib.request.urlopen(req, timeout=25) as resp:
                    body = json.loads(resp.read().decode("utf-8"))
                    txt = body["candidates"][0]["content"]["parts"][0]["text"]
                    parsed = json.loads(txt)
                    base_res = self.analyze_extracted_text(parsed.get("raw_ocr_text", ""))
                    base_res.update(parsed)
                    base_res["engine_mode"] = "gemini_2.5_flash_vision_ocr"
                    return base_res
            except Exception as e:
                print(f"[OCR Vision Fallback]: {e}")

        return None
