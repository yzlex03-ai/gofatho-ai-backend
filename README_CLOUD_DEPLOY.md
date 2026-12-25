---
title: Gofatho AI RAG & Voice Server
emoji: 🇪🇹
colorFrom: green
colorTo: yellow
sdk: docker
app_port: 7860
pinned: true
---

# 🇪🇹 Gofatho AI — Cloud Hybrid RAG + Gemini 2.5 Flash Native Chat Server (v3.0)

This repository contains both:
1. **Option A — Direct On-Device SQLite RAG + Gemini Native Chat** inside the Flutter Android/iOS Mobile App (`flutter_app/`) and Web Studio (`gofatho_ai_studio.html`), where the phone itself queries `gofatho_ai_master.sqlite` locally and connects directly to `gemini-2.5-flash`.
2. **Option B — Hosted Cloud FastAPI RAG + Gemini Server** (`backend/fastapi_rag_server.py` + `Dockerfile`), so public mobile users can chat in native Gofatho without needing their own API key.

## 🚀 Free 2-Minute Cloud Deployment Guide

### Method 1: Deploy Free on Hugging Face Spaces (Recommended — Free 16 GB RAM CPU)
1. Go to [huggingface.co/new-space](https://huggingface.co/new-space).
2. Name your Space **`gofatho-ai-server`**, select **`Docker`** as the Space SDK, and choose **`Blank`**.
3. Upload `Dockerfile`, `README.md` (with the YAML header above), `backend/`, and `data/gofatho_ai_master.sqlite`.
4. In your Space's **Settings -> Variables and secrets**, click **New secret**:
   - Name: `GEMINI_API_KEY`
   - Value: *(Your free API key from [Google AI Studio](https://aistudio.google.com/apikey))*
5. Once running, your public API URL will be:
   `https://<your-hf-username>-gofatho-ai-server.hf.space`
   Paste this URL into the **AI Settings** modal of your Gofatho AI Android app!

### Method 2: Deploy Free on Render.com (1-Click Blueprint)
1. Push this folder to a GitHub repository.
2. On [dashboard.render.com](https://dashboard.render.com), click **New -> Blueprint** and select your repository (`render.yaml` is detected automatically).
3. Enter your `GEMINI_API_KEY` when prompted and click **Apply**.

## Request limits (protects your Gemini key)

The server limits how often each client can call it, so nobody can run up the bill on the server's `GEMINI_API_KEY`. Every limit answers **HTTP 429** with a `Retry-After` header when it is reached, and the app then falls back to its offline answers. Set these as environment variables (Render: *Environment*; Hugging Face: *Settings -> Variables and secrets*). Leave one unset to keep its default.

| Variable | Default | What it limits |
|---|---|---|
| `GOFATHO_RATE_LIMIT_PER_MIN` | `60` | Requests per minute from one client to any one endpoint (the health check is never limited). |
| `GOFATHO_GEMINI_RATE_LIMIT_PER_MIN` | `10` | Gemini calls per minute from one client, across chat, translate and photo OCR together. |
| `GOFATHO_GEMINI_RATE_LIMIT_PER_DAY` | `100` | Gemini calls from one client in any 24 hours. |
| `GOFATHO_GEMINI_DAILY_CAP` | `500` | Gemini calls from all clients together per day (resets at midnight UTC). `0` switches the server's key off. |
| `GOFATHO_TRUSTED_PROXY_HOPS` | `0` | How many proxies sit in front of the server (see below). |

- The Gemini limits count only calls paid with the server's own key. A user who enters their own key in the app is not counted.
- **Client addresses behind a proxy:** Render and Hugging Face put proxies in front of the server, so by default every user looks like the same address and shares one allowance. To count each user separately, open `/api/v1/health` with a plain request (for example `curl https://<your-server>/api/v1/health`) and read `request_forwarded_for_entries`. Set `GOFATHO_TRUSTED_PROXY_HOPS` to that number. The server then reads the client address from that far from the right of `X-Forwarded-For`, which only the proxies write, so a client cannot fake it. Don't set it higher than that number. Leave Uvicorn's own `FORWARDED_ALLOW_IPS` setting unset, or the proxies would be counted twice.
- The counters are kept in memory. They start again when the server restarts and are not shared if you run more than one copy of the server. The daily cap is still the most Gemini calls the server's key can make per day on one copy.
- `/api/v1/health` shows the limits in force and `gemini_server_key_calls_today`.

## Size limits

The server refuses a text that is too long before it searches or calls Gemini. The answer is one plain sentence in `detail`. The numbers are in `backend/request_safety.py`.

| What | Most it takes | Answer when over |
|---|---|---|
| A question, or a text to translate | 2,000 characters | HTTP 422 |
| Each long field of a correction | 2,000 characters | HTTP 422 |
| Text already read from a page | 6,000 characters | HTTP 422 |
| A photo (base64) | 8,000,000 characters, about a 6 MB photo | HTTP 422 |
| A whole request | about 8 MB | HTTP 413 |
| The part of an address after `?` | 8,000 bytes | HTTP 414 |

A photo that Gemini could not read answers HTTP 502, and HTTP 503 when there is no Gemini key to read it with.
