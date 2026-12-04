use crate::config::resolve_api_url;
use crate::protocol::{
    AppConfig, CharacterPracticePayload, ComicChaptersResponse, ComicDictionaryEntry,
    ComicDictionaryExample, ComicLibraryResponse, PracticeCharacterItem, QueuedStudyReview,
    RawApiComicPackage, SaveVocabularyRequest, StartStudySessionRequest, StudyCard,
    StudyDeckSummary, StudySessionPayload, StudySummaryPayload, UpdateProgressRequest,
};
use anyhow::{anyhow, bail, Context, Result};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::time::Duration;
use ureq::tls::{RootCerts, TlsConfig, TlsProvider};
use ureq::Agent;

fn build_http_agent() -> Agent {
    let tls = TlsConfig::builder()
        .provider(TlsProvider::Rustls)
        .root_certs(RootCerts::WebPki)
        .build();

    Agent::new_with_config(
        Agent::config_builder()
            .timeout_global(Some(Duration::from_secs(45)))
            .http_status_as_error(false)
            .tls_config(tls)
            .build(),
    )
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ClaimedDeviceUser {
    pub name: String,
    #[serde(default)]
    pub languages: Vec<String>,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ClaimedDeviceResponse {
    pub api_key: String,
    pub device_name: String,
    pub user: ClaimedDeviceUser,
}

pub fn claim_device_link_code(code: &str, device_model: &str) -> Result<ClaimedDeviceResponse> {
    #[derive(Serialize)]
    #[serde(rename_all = "camelCase")]
    struct Body<'a> {
        code: &'a str,
        device_model: &'a str,
    }

    let agent = build_http_agent();
    let url = format!("{}/v1/device-link/claim", resolve_api_url());
    let mut resp = agent
        .post(&url)
        .send_json(&Body {
            code: code.trim(),
            device_model,
        })
        .context("Could not reach Lexirise. Check your Wi-Fi connection.")?;

    let status = resp.status().as_u16();
    let body = resp.body_mut().read_to_string()?;
    if !(200..300).contains(&status) {
        let message = extract_error_message(&body, status);
        bail!("{message}");
    }
    serde_json::from_str(&body).context("Invalid pairing response from Lexirise")
}

fn extract_error_message(body: &str, status: u16) -> String {
    serde_json::from_str::<Value>(body)
        .ok()
        .and_then(|v| {
            v.get("message")
                .or_else(|| v.get("error"))
                .and_then(|m| m.as_str())
                .map(|s| s.to_string())
        })
        .unwrap_or_else(|| format!("HTTP {status}"))
}

pub struct LexiriseClient {
    agent: Agent,
    base_url: String,
    api_key: String,
    device_id: String,
}

impl LexiriseClient {
    pub fn from_config(config: &AppConfig) -> Result<Self> {
        if config.api_key.trim().is_empty() {
            bail!("Connect your Lexirise account first using a 6-digit pairing code.");
        }

        Ok(Self {
            agent: build_http_agent(),
            base_url: resolve_api_url(),
            api_key: config.api_key.trim().to_string(),
            device_id: config.device_id.clone(),
        })
    }

    fn auth_header(&self) -> String {
        format!("Bearer {}", self.api_key)
    }

    fn url(&self, path: &str) -> String {
        format!("{}{}", self.base_url, path)
    }

    fn check_status(status: u16, body: &str, context_label: &str) -> Result<()> {
        if (200..300).contains(&status) {
            return Ok(());
        }
        let message = extract_error_message(body, status);
        match status {
            401 => bail!("Session disconnected (401): pair your reMarkable again in Settings."),
            403 => bail!("Lexirise Pro required (403): {message}"),
            404 => bail!("Not found (404): {message}"),
            429 => bail!("Rate limited (429): {message}"),
            _ => bail!("{context_label} failed ({status}): {message}"),
        }
    }

    pub fn fetch_user_languages(&self) -> Result<Vec<String>> {
        let mut resp = self
            .agent
            .get(&self.url("/v1/settings"))
            .header("Authorization", &self.auth_header())
            .call()
            .context("failed to load Lexirise settings")?;
        let status = resp.status().as_u16();
        let body = resp.body_mut().read_to_string()?;
        Self::check_status(status, &body, "fetch settings")?;
        let parsed: Value = serde_json::from_str(&body).context("invalid settings JSON")?;
        let langs = parsed
            .get("languages")
            .and_then(|v| v.as_array())
            .map(|arr| {
                arr.iter()
                    .filter_map(|v| v.as_str().map(|s| s.to_string()))
                    .collect::<Vec<_>>()
            })
            .unwrap_or_default();
        Ok(langs)
    }

    pub fn fetch_library(
        &self,
        scope: &str,
        q: Option<&str>,
        language: Option<&str>,
    ) -> Result<ComicLibraryResponse> {
        let mut req = self
            .agent
            .get(&self.url("/v1/comics/library"))
            .header("Authorization", &self.auth_header())
            .query("scope", scope)
            .query("limit", "60");

        if let Some(q_val) = q.map(str::trim).filter(|s| !s.is_empty()) {
            req = req.query("q", q_val);
        }
        if let Some(lang) = language.map(str::trim).filter(|s| !s.is_empty()) {
            req = req.query("language", lang);
        }

        let mut resp = req.call().context("failed to reach Lexirise server")?;
        let status = resp.status().as_u16();
        let text = resp.body_mut().read_to_string()?;
        Self::check_status(status, &text, "fetch library")?;
        serde_json::from_str(&text).context("invalid library response JSON")
    }

    pub fn fetch_chapters(&self, series_id: i64, order: &str) -> Result<ComicChaptersResponse> {
        let path = format!("/v1/comics/series/{series_id}/chapters");
        let mut resp = self
            .agent
            .get(&self.url(&path))
            .header("Authorization", &self.auth_header())
            .query("limit", "200")
            .query("order", order)
            .call()
            .context("failed to fetch comic chapters")?;
        let status = resp.status().as_u16();
        let text = resp.body_mut().read_to_string()?;
        Self::check_status(status, &text, "fetch chapters")?;
        serde_json::from_str(&text).context("invalid chapters response JSON")
    }

    pub fn fetch_chapter_package(&self, chapter_id: i64) -> Result<RawApiComicPackage> {
        let path = format!("/v1/comics/chapters/{chapter_id}/package");
        let mut resp = self
            .agent
            .get(&self.url(&path))
            .header("Authorization", &self.auth_header())
            .call()
            .context("failed to download comic chapter package")?;
        let status = resp.status().as_u16();
        let text = resp
            .body_mut()
            .with_config()
            .limit(20 * 1024 * 1024)
            .read_to_string()?;
        Self::check_status(status, &text, "download chapter package")?;
        serde_json::from_str(&text).context("invalid chapter package JSON")
    }

    pub fn download_page_image(
        &self,
        image_path: &str,
        max_width: u32,
        grayscale: bool,
    ) -> Result<Vec<u8>> {
        let url = if image_path.starts_with("http://") || image_path.starts_with("https://") {
            image_path.to_string()
        } else {
            self.url(image_path)
        };

        let mut req = self
            .agent
            .get(&url)
            .header("Authorization", &self.auth_header())
            .query("maxWidth", &max_width.to_string())
            .query("format", "jpeg");
        if grayscale {
            req = req.query("grayscale", "true");
        }

        let mut resp = req.call().context("failed to download comic page image")?;
        let status = resp.status().as_u16();
        if !(200..300).contains(&status) {
            let body = resp.body_mut().read_to_string().unwrap_or_default();
            Self::check_status(status, &body, "download page image")?;
        }
        resp.body_mut()
            .with_config()
            .limit(25 * 1024 * 1024)
            .read_to_vec()
            .context("failed to read comic page image bytes")
    }

    pub fn download_series_thumbnail(
        &self,
        series_id: i64,
        grayscale: bool,
    ) -> Result<Vec<u8>> {
        let path = format!("/v1/comics/series/{series_id}/thumbnail");
        let mut req = self
            .agent
            .get(&self.url(&path))
            .header("Authorization", &self.auth_header())
            .query("width", "320")
            .query("height", "440");
        if grayscale {
            req = req.query("grayscale", "true");
        }
        let mut resp = req.call().context("failed to download series thumbnail")?;
        let status = resp.status().as_u16();
        if !(200..300).contains(&status) {
            let body = resp.body_mut().read_to_string().unwrap_or_default();
            Self::check_status(status, &body, "download thumbnail")?;
        }
        resp.body_mut()
            .with_config()
            .limit(4 * 1024 * 1024)
            .read_to_vec()
            .context("failed to read thumbnail bytes")
    }

    pub fn save_vocabulary(&self, req: &SaveVocabularyRequest) -> Result<Option<i64>> {
        let clamped_proficiency = req.proficiency.clamp(0, 4);

        if let Some(vocab_id) = req.vocabulary_id.filter(|&id| id > 0) {
            self.update_vocabulary_proficiency(vocab_id, clamped_proficiency, req.notes.as_deref())?;
            return Ok(Some(vocab_id));
        }

        if clamped_proficiency == 0 {
            return Ok(None);
        }

        #[derive(Serialize)]
        #[serde(rename_all = "camelCase")]
        struct PostBody<'a> {
            language: &'a str,
            text: &'a str,
            mode: &'static str,
            proficiency: i32,
            #[serde(skip_serializing_if = "Option::is_none")]
            translation: Option<&'a str>,
            #[serde(skip_serializing_if = "Option::is_none")]
            notes: Option<&'a str>,
            #[serde(skip_serializing_if = "Option::is_none")]
            source_segment_id: Option<i64>,
            #[serde(skip_serializing_if = "Option::is_none")]
            chapter_id: Option<i64>,
            #[serde(skip_serializing_if = "Option::is_none")]
            context_lemma_entry_id: Option<i64>,
            #[serde(skip_serializing_if = "Option::is_none")]
            dictionary_id: Option<i64>,
        }

        let lookup_text = req
            .lemma
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .unwrap_or(req.surface.trim());

        let mut resp = self
            .agent
            .post(&self.url("/v1/vocabulary"))
            .header("Authorization", &self.auth_header())
            .send_json(&PostBody {
                language: &req.language,
                text: lookup_text,
                mode: "word",
                proficiency: clamped_proficiency,
                translation: req.translation.as_deref(),
                notes: req.notes.as_deref(),
                source_segment_id: req.segment_id,
                chapter_id: Some(req.chapter_id),
                context_lemma_entry_id: req.lemma_entry_id,
                dictionary_id: req.entry_id,
            })
            .context("failed to save vocabulary item")?;
        let status = resp.status().as_u16();
        let text = resp.body_mut().read_to_string()?;
        Self::check_status(status, &text, "save vocabulary")?;

        let parsed: Value = serde_json::from_str(&text).unwrap_or(Value::Null);
        let saved_id = parsed
            .get("result")
            .and_then(|r| r.get("savedExpressionId"))
            .and_then(|v| v.as_i64())
            .or_else(|| {
                parsed
                    .get("item")
                    .and_then(|i| i.get("id"))
                    .and_then(|v| v.as_i64())
            });
        Ok(saved_id)
    }

    pub fn update_vocabulary_proficiency(
        &self,
        vocabulary_id: i64,
        proficiency: i32,
        notes: Option<&str>,
    ) -> Result<()> {
        #[derive(Serialize)]
        #[serde(rename_all = "camelCase")]
        struct PatchBody<'a> {
            proficiency: i32,
            #[serde(skip_serializing_if = "Option::is_none")]
            notes: Option<&'a str>,
        }
        let path = format!("/v1/vocabulary/{vocabulary_id}");
        let mut resp = self
            .agent
            .patch(&self.url(&path))
            .header("Authorization", &self.auth_header())
            .send_json(&PatchBody {
                proficiency: proficiency.clamp(0, 4),
                notes,
            })
            .context("failed to update vocabulary proficiency")?;
        let status = resp.status().as_u16();
        let text = resp.body_mut().read_to_string()?;
        Self::check_status(status, &text, "update vocabulary")?;
        Ok(())
    }

    pub fn lookup_dictionary(
        &self,
        language: &str,
        text: &str,
    ) -> Result<ComicDictionaryEntry> {
        #[derive(Serialize)]
        struct Body<'a> {
            language: &'a str,
            text: &'a str,
        }

        let mut resp = self
            .agent
            .post(&self.url("/v1/dictionary/lookup"))
            .header("Authorization", &self.auth_header())
            .send_json(&Body { language, text })
            .context("failed to call dictionary lookup")?;
        let status = resp.status().as_u16();
        let body = resp.body_mut().read_to_string()?;
        Self::check_status(status, &body, "dictionary lookup")?;

        let raw: Value = serde_json::from_str(&body).context("invalid dictionary lookup JSON")?;
        let id = raw
            .get("entry_id")
            .or_else(|| raw.get("id"))
            .and_then(|v| v.as_i64())
            .unwrap_or(0);
        let word = raw
            .get("word")
            .and_then(|v| v.as_str())
            .unwrap_or(text)
            .to_string();
        let lang = raw
            .get("lang")
            .and_then(|v| v.as_str())
            .unwrap_or(language)
            .to_string();
        let reading = raw
            .get("transliteration")
            .and_then(|v| v.as_str())
            .map(|s| s.to_string())
            .or_else(|| {
                raw.get("multipleReadings")
                    .and_then(|m| m.get("primary"))
                    .and_then(|v| v.as_str())
                    .map(|s| s.to_string())
            });

        let mut definitions = Vec::new();
        let mut part_of_speech = Vec::new();
        let mut examples = Vec::new();

        if let Some(arr) = raw.get("translations").and_then(|v| v.as_array()) {
            for item in arr {
                if let Some(tr) = item.get("translation").and_then(|v| v.as_str()) {
                    let trimmed = tr.trim();
                    if !trimmed.is_empty() && !definitions.iter().any(|d| d == trimmed) {
                        definitions.push(trimmed.to_string());
                    }
                }
                if let Some(pos_arr) = item.get("part_of_speech").and_then(|v| v.as_array()) {
                    for p in pos_arr {
                        if let Some(ps) = p.as_str().map(str::trim).filter(|s| !s.is_empty()) {
                            if !part_of_speech.iter().any(|x| x == ps) {
                                part_of_speech.push(ps.to_string());
                            }
                        }
                    }
                }
                if let Some(ex_arr) = item.get("examples").and_then(|v| v.as_array()) {
                    for ex in ex_arr {
                        if examples.len() >= 2 {
                            break;
                        }
                        if let (Some(t), Some(tr)) = (
                            ex.get("text").and_then(|v| v.as_str()),
                            ex.get("translation").and_then(|v| v.as_str()),
                        ) {
                            examples.push(ComicDictionaryExample {
                                text: t.to_string(),
                                translation: tr.to_string(),
                            });
                        }
                    }
                }
            }
        }

        let rank = raw.get("rank").and_then(|v| v.as_i64());

        Ok(ComicDictionaryEntry {
            id,
            word,
            lang,
            reading,
            definitions,
            part_of_speech,
            rank,
            proficiency: 0,
            vocabulary_id: None,
            examples,
        })
    }

    pub fn explain_context(
        &self,
        language: &str,
        text: &str,
        char_start: i32,
        char_end: i32,
        question: Option<&str>,
    ) -> Result<String> {
        #[derive(Serialize)]
        #[serde(rename_all = "camelCase")]
        struct Body<'a> {
            language: &'a str,
            text: &'a str,
            char_start: i32,
            char_end: i32,
            #[serde(skip_serializing_if = "Option::is_none")]
            question: Option<&'a str>,
        }

        let mut resp = self
            .agent
            .post(&self.url("/v1/analyze/context"))
            .header("Authorization", &self.auth_header())
            .send_json(&Body {
                language,
                text,
                char_start: char_start.max(0),
                char_end: char_end.max(char_start + 1),
                question,
            })
            .context("failed to request contextual explanation")?;
        let status = resp.status().as_u16();
        let body = resp.body_mut().read_to_string()?;
        Self::check_status(status, &body, "context explanation")?;

        let parsed: Value = serde_json::from_str(&body).context("invalid context JSON")?;
        let answer = parsed
            .get("answer")
            .or_else(|| parsed.get("explanation"))
            .or_else(|| parsed.get("text"))
            .and_then(|v| v.as_str())
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty())
            .ok_or_else(|| anyhow!("No explanation returned by server"))?;
        Ok(answer)
    }

    pub fn save_progress(&self, req: &UpdateProgressRequest) -> Result<()> {
        #[derive(Serialize)]
        #[serde(rename_all = "camelCase")]
        struct Body<'a> {
            page_index: i32,
            total_pages: i32,
            #[serde(skip_serializing_if = "Option::is_none")]
            completed: Option<bool>,
            #[serde(skip_serializing_if = "Option::is_none")]
            active_seconds: Option<i32>,
            device_id: &'a str,
        }

        let path = format!("/v1/comics/chapters/{}/progress", req.chapter_id);
        let mut resp = self
            .agent
            .post(&self.url(&path))
            .header("Authorization", &self.auth_header())
            .send_json(&Body {
                page_index: req.page_index.max(0),
                total_pages: req.total_pages.max(1),
                completed: req.completed,
                active_seconds: req.active_seconds,
                device_id: &self.device_id,
            })
            .context("failed to sync reading progress")?;
        let status = resp.status().as_u16();
        let body = resp.body_mut().read_to_string()?;
        Self::check_status(status, &body, "save progress")?;
        Ok(())
    }

    // === SRS Study & Practice APIs ===

    pub fn fetch_study_summary(
        &self,
        language: Option<&str>,
        known_languages: Vec<String>,
    ) -> Result<StudySummaryPayload> {
        let mut req = self
            .agent
            .get(&self.url("/v1/study/summary"))
            .header("Authorization", &self.auth_header());
        if let Some(lang) = language.map(str::trim).filter(|s| !s.is_empty()) {
            req = req.query("language", lang);
        }
        let mut resp = req.call().context("failed to load SRS summary")?;
        let status = resp.status().as_u16();
        let body = resp.body_mut().read_to_string()?;
        Self::check_status(status, &body, "study summary")?;

        let raw: Value = serde_json::from_str(&body).context("invalid study summary JSON")?;
        let decks: Vec<StudyDeckSummary> = raw
            .get("decks")
            .cloned()
            .and_then(|v| serde_json::from_value(v).ok())
            .unwrap_or_default();

        Ok(StudySummaryPayload {
            language: raw
                .get("language")
                .and_then(|v| v.as_str())
                .map(|s| s.to_string()),
            languages: known_languages,
            due_count: raw.get("dueCount").and_then(|v| v.as_i64()).unwrap_or(0),
            new_count: raw.get("newCount").and_then(|v| v.as_i64()).unwrap_or(0),
            reviewed_today: raw
                .get("reviewedToday")
                .and_then(|v| v.as_i64())
                .unwrap_or(0),
            today_card_count: raw
                .get("today")
                .and_then(|t| t.get("cardCount"))
                .and_then(|v| v.as_i64())
                .unwrap_or(0),
            today_due_count: raw
                .get("today")
                .and_then(|t| t.get("dueCount"))
                .and_then(|v| v.as_i64())
                .unwrap_or(0),
            today_new_count: raw
                .get("today")
                .and_then(|t| t.get("newCount"))
                .and_then(|v| v.as_i64())
                .unwrap_or(0),
            daily_new_limit: raw
                .get("newCards")
                .and_then(|n| n.get("dailyLimit"))
                .and_then(|v| v.as_i64())
                .unwrap_or(20),
            remaining_new_today: raw
                .get("newCards")
                .and_then(|n| n.get("remainingToday"))
                .and_then(|v| v.as_i64())
                .unwrap_or(0),
            decks,
        })
    }

    pub fn start_study_session(
        &self,
        req: &StartStudySessionRequest,
    ) -> Result<StudySessionPayload> {
        let mode = req
            .mode
            .as_deref()
            .filter(|m| matches!(*m, "study" | "cram"))
            .unwrap_or("study");
        let source_type = req.source_type.as_deref().unwrap_or("today");

        let mut source_obj = serde_json::Map::new();
        source_obj.insert("type".to_string(), Value::String(source_type.to_string()));
        if let Some(deck_id) = req.deck_id {
            source_obj.insert("deckId".to_string(), Value::Number(deck_id.into()));
        }
        if let Some(ref ids) = req.vocabulary_ids {
            if !ids.is_empty() {
                source_obj.insert(
                    "vocabularyIds".to_string(),
                    Value::Array(ids.iter().map(|id| Value::Number((*id).into())).collect()),
                );
            }
        }

        let mut body = serde_json::Map::new();
        body.insert("language".to_string(), Value::String(req.language.clone()));
        body.insert("mode".to_string(), Value::String(mode.to_string()));
        body.insert("source".to_string(), Value::Object(source_obj));
        if let Some(ref dirs) = req.directions {
            if !dirs.is_empty() {
                body.insert(
                    "directions".to_string(),
                    Value::Array(dirs.iter().map(|d| Value::String(d.clone())).collect()),
                );
            }
        }
        if let Some(limit) = req.limit {
            body.insert(
                "limit".to_string(),
                Value::Number(limit.clamp(1, 100).into()),
            );
        }

        let mut filters = serde_json::Map::new();
        if let Some(ref profs) = req.proficiency {
            if !profs.is_empty() {
                filters.insert(
                    "proficiency".to_string(),
                    Value::Array(
                        profs
                            .iter()
                            .filter(|&&p| (1..=4).contains(&p))
                            .map(|&p| Value::Number(p.into()))
                            .collect(),
                    ),
                );
            }
        }
        if let Some(ref unit_type) = req.unit_type {
            if matches!(unit_type.as_str(), "word" | "sentence" | "both") {
                filters.insert("unitType".to_string(), Value::String(unit_type.clone()));
            }
        }
        if !filters.is_empty() {
            body.insert("filters".to_string(), Value::Object(filters));
        }

        let mut resp = self
            .agent
            .post(&self.url("/v1/study/sessions"))
            .header("Authorization", &self.auth_header())
            .send_json(&Value::Object(body))
            .context("failed to start study session")?;

        let status = resp.status().as_u16();
        let text = resp.body_mut().read_to_string()?;
        if status == 422 {
            let msg = extract_error_message(&text, status);
            return Ok(StudySessionPayload {
                purpose: req.purpose.clone(),
                session_id: String::new(),
                mode: mode.to_string(),
                language: req.language.clone(),
                cards: Vec::new(),
                empty_message: Some(msg),
            });
        }
        Self::check_status(status, &text, "start study session")?;

        #[derive(Deserialize)]
        #[serde(rename_all = "camelCase")]
        struct RawSession {
            session_id: String,
            mode: String,
            language: String,
            cards: Vec<StudyCard>,
        }

        let parsed: RawSession =
            serde_json::from_str(&text).context("invalid study session JSON")?;
        Ok(StudySessionPayload {
            purpose: req.purpose.clone(),
            session_id: parsed.session_id,
            mode: parsed.mode,
            language: parsed.language,
            cards: parsed.cards,
            empty_message: None,
        })
    }

    pub fn submit_study_review(&self, review: &QueuedStudyReview) -> Result<Option<String>> {
        #[derive(Serialize)]
        #[serde(rename_all = "camelCase")]
        struct ReviewItem<'a> {
            id: &'a str,
            vocabulary_id: i64,
            direction: &'a str,
            rating: &'a str,
            reviewed_at: &'a str,
            #[serde(skip_serializing_if = "Option::is_none")]
            duration_ms: Option<i64>,
        }

        #[derive(Serialize)]
        struct Body<'a> {
            reviews: [ReviewItem<'a>; 1],
        }

        let path = format!("/v1/study/sessions/{}/reviews", review.session_id);
        let mut resp = self
            .agent
            .post(&self.url(&path))
            .header("Authorization", &self.auth_header())
            .send_json(&Body {
                reviews: [ReviewItem {
                    id: &review.review_id,
                    vocabulary_id: review.vocabulary_id,
                    direction: &review.direction,
                    rating: &review.rating,
                    reviewed_at: &review.reviewed_at,
                    duration_ms: review.duration_ms,
                }],
            })
            .context("failed to submit study review")?;

        let status = resp.status().as_u16();
        let text = resp.body_mut().read_to_string()?;
        Self::check_status(status, &text, "submit study review")?;

        let parsed: Value = serde_json::from_str(&text).unwrap_or(Value::Null);
        let next_due = parsed
            .get("results")
            .and_then(|r| r.as_array())
            .and_then(|a| a.first())
            .and_then(|first| first.get("card"))
            .and_then(|c| c.get("dueAt"))
            .and_then(|d| d.as_str())
            .map(|s| s.to_string());
        Ok(next_due)
    }

    pub fn fetch_character_practice(
        &self,
        language: &str,
        source: &str,
        limit: i32,
    ) -> Result<CharacterPracticePayload> {
        let mut resp = self
            .agent
            .get(&self.url("/v1/study/characters"))
            .header("Authorization", &self.auth_header())
            .query("language", language)
            .query("source", source)
            .query("limit", &limit.clamp(1, 60).to_string())
            .call()
            .context("failed to fetch character practice list")?;
        let status = resp.status().as_u16();
        let text = resp.body_mut().read_to_string()?;
        Self::check_status(status, &text, "character practice")?;

        #[derive(Deserialize)]
        #[serde(rename_all = "camelCase")]
        struct RawChars {
            language: String,
            source: String,
            characters: Vec<PracticeCharacterItem>,
            total_candidates: i64,
        }

        let parsed: RawChars =
            serde_json::from_str(&text).context("invalid character practice JSON")?;
        Ok(CharacterPracticePayload {
            language: parsed.language,
            source: parsed.source,
            characters: parsed.characters,
            total_candidates: parsed.total_candidates,
        })
    }
}
