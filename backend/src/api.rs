use crate::config::resolve_api_url;
use crate::protocol::{
    AppConfig, CharacterPracticePayload, ComicChaptersResponse, ComicLibraryResponse,
    PracticeCharacterItem, QueuedStudyReview, RawApiComicPackage, RichBreakdownChar,
    RichCharacterComponent, RichCharacterInfo, RichSupplementalGroup, RichTopWord,
    RichWordDetails, RichWordExample, RichWordSense, SaveVocabularyRequest,
    SavedStudySessionSummary, StartStudySessionRequest, StudyCard, StudyDeckSummary,
    StudySessionPayload, StudySummaryPayload, UpdateProgressRequest,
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

    pub fn fetch_vocabulary_notes(&self, vocabulary_id: i64) -> Option<String> {
        let path = format!("/v1/vocabulary/{vocabulary_id}");
        let mut resp = self
            .agent
            .get(&self.url(&path))
            .header("Authorization", &self.auth_header())
            .call()
            .ok()?;
        let status = resp.status().as_u16();
        if !(200..300).contains(&status) {
            return None;
        }
        let body = resp.body_mut().read_to_string().ok()?;
        let parsed: Value = serde_json::from_str(&body).ok()?;
        parsed
            .get("notes")
            .and_then(|v| v.as_str())
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty())
    }

    pub fn lookup_dictionary_rich(
        &self,
        language: &str,
        text: &str,
        vocabulary_id: Option<i64>,
    ) -> Result<RichWordDetails> {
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
        let body = resp
            .body_mut()
            .with_config()
            .limit(4 * 1024 * 1024)
            .read_to_string()?;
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
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty())
            .or_else(|| {
                raw.get("multipleReadings")
                    .and_then(|m| m.get("primary"))
                    .and_then(|v| v.as_str())
                    .map(|s| s.trim().to_string())
                    .filter(|s| !s.is_empty())
            });

        let mut alternative_readings: Vec<String> = Vec::new();
        if let Some(alts) = raw
            .get("multipleReadings")
            .and_then(|m| m.get("alternatives"))
            .and_then(|v| v.as_array())
        {
            for item in alts {
                let r = item
                    .as_str()
                    .or_else(|| item.get("reading").and_then(|v| v.as_str()))
                    .map(str::trim)
                    .filter(|s| !s.is_empty());
                if let Some(r) = r {
                    if reading.as_deref() != Some(r)
                        && !alternative_readings.iter().any(|x| x == r)
                        && alternative_readings.len() < 5
                    {
                        alternative_readings.push(r.to_string());
                    }
                }
            }
        }

        let mut other_forms: Vec<String> = Vec::new();
        if let Some(forms) = raw.get("sharedCharacterForms").and_then(|v| v.as_array()) {
            for f in forms {
                if let Some(s) = f.as_str().map(str::trim).filter(|s| !s.is_empty()) {
                    if s != word && !other_forms.iter().any(|x| x == s) && other_forms.len() < 4 {
                        other_forms.push(s.to_string());
                    }
                }
            }
        }

        let rank = raw.get("rank").and_then(|v| v.as_i64());
        let frequency_score = raw.get("frequency_score").and_then(|v| v.as_f64());

        let mut system_tags: Vec<String> = Vec::new();
        if let Some(tags) = raw.get("system_tags").and_then(|v| v.as_array()) {
            for tag in tags {
                if let Some(s) = tag.as_str().map(str::trim).filter(|s| !s.is_empty()) {
                    if system_tags.len() < 6 {
                        system_tags.push(s.to_string());
                    }
                }
            }
        }

        let mut definitions = Vec::new();
        let mut part_of_speech = Vec::new();
        let mut senses = Vec::new();
        let mut examples = Vec::new();

        if let Some(arr) = raw.get("translations").and_then(|v| v.as_array()) {
            for item in arr {
                let translation = item
                    .get("translation")
                    .and_then(|v| v.as_str())
                    .map(str::trim)
                    .unwrap_or("");
                let mut sense_pos = Vec::new();
                if let Some(pos_arr) = item.get("part_of_speech").and_then(|v| v.as_array()) {
                    for p in pos_arr {
                        if let Some(ps) = p.as_str().map(str::trim).filter(|s| !s.is_empty()) {
                            if !sense_pos.iter().any(|x| x == ps) {
                                sense_pos.push(ps.to_string());
                            }
                            if !part_of_speech.iter().any(|x| x == ps) && part_of_speech.len() < 6 {
                                part_of_speech.push(ps.to_string());
                            }
                        }
                    }
                }
                let mut labels = Vec::new();
                if let Some(lab_arr) = item.get("labels").and_then(|v| v.as_array()) {
                    for l in lab_arr {
                        if let Some(ls) = l.as_str().map(str::trim).filter(|s| !s.is_empty()) {
                            if labels.len() < 4 {
                                labels.push(ls.to_string());
                            }
                        }
                    }
                }
                let sense_reading = item
                    .get("reading")
                    .and_then(|v| v.as_str())
                    .map(|s| s.trim().to_string())
                    .filter(|s| !s.is_empty());
                let sense_notes = item
                    .get("notes")
                    .or_else(|| item.get("usage_notes"))
                    .and_then(|v| v.as_str())
                    .map(|s| s.trim().to_string())
                    .filter(|s| !s.is_empty());

                if !translation.is_empty() {
                    if !definitions.iter().any(|d| d == translation) && definitions.len() < 10 {
                        definitions.push(translation.to_string());
                    }
                    if senses.len() < 10 {
                        senses.push(RichWordSense {
                            translation: translation.to_string(),
                            part_of_speech: sense_pos,
                            reading: sense_reading,
                            labels,
                            notes: sense_notes,
                        });
                    }
                }

                if let Some(ex_arr) = item.get("examples").and_then(|v| v.as_array()) {
                    for ex in ex_arr {
                        if examples.len() >= 6 {
                            break;
                        }
                        if let (Some(t), Some(tr)) = (
                            ex.get("text").and_then(|v| v.as_str()).map(str::trim),
                            ex.get("translation").and_then(|v| v.as_str()).map(str::trim),
                        ) {
                            if !t.is_empty()
                                && !tr.is_empty()
                                && !examples.iter().any(|e: &RichWordExample| e.text == t)
                            {
                                let ex_reading = ex
                                    .get("reading")
                                    .or_else(|| ex.get("transliteration"))
                                    .and_then(|v| v.as_str())
                                    .map(|s| s.trim().to_string())
                                    .filter(|s| !s.is_empty());
                                examples.push(RichWordExample {
                                    text: t.to_string(),
                                    translation: tr.to_string(),
                                    reading: ex_reading,
                                });
                            }
                        }
                    }
                }
            }
        }

        let origin = raw.get("origin").and_then(|v| {
            if let Some(s) = v.as_str() {
                let t = s.trim();
                if !t.is_empty() {
                    return Some(t.to_string());
                }
            }
            if let Some(obj) = v.as_object() {
                let mut parts = Vec::new();
                if let Some(src_lang) = obj.get("sourceLanguage").and_then(|x| x.as_str()) {
                    parts.push(format!("From {src_lang}"));
                }
                if let Some(term) = obj.get("sourceTerm").and_then(|x| x.as_str()) {
                    parts.push(term.to_string());
                }
                if let Some(meaning) = obj.get("meaning").and_then(|x| x.as_str()) {
                    parts.push(format!("(\"{meaning}\")"));
                }
                if !parts.is_empty() {
                    return Some(parts.join(" "));
                }
            }
            None
        });

        let mut breakdown = Vec::new();
        if let Some(arr) = raw.get("breakdown").and_then(|v| v.as_array()) {
            for b in arr.iter().take(12) {
                if let Some(t) = b.get("text").and_then(|v| v.as_str()) {
                    breakdown.push(RichBreakdownChar {
                        text: t.to_string(),
                        entry_id: b.get("entryId").and_then(|v| v.as_i64()),
                        is_word_like: b
                            .get("isWordLike")
                            .and_then(|v| v.as_bool())
                            .unwrap_or(true),
                    });
                }
            }
        }

        let character_info = raw.get("characterInfo").and_then(|ci| {
            let obj = ci.as_object()?;
            let ch = obj
                .get("character")
                .and_then(|v| v.as_str())
                .unwrap_or(&word)
                .to_string();
            let hint = obj
                .get("hint")
                .and_then(|v| v.as_str())
                .map(|s| s.trim().to_string())
                .filter(|s| !s.is_empty());
            let radical = obj
                .get("radical")
                .and_then(|v| v.as_str())
                .map(|s| s.trim().to_string())
                .filter(|s| !s.is_empty());
            let stroke_count = obj
                .get("strokeCount")
                .or_else(|| obj.get("stroke_count"))
                .and_then(|v| v.as_i64())
                .or_else(|| {
                    obj.get("images")
                        .and_then(|v| v.as_array())
                        .and_then(|imgs| {
                            imgs.iter().find_map(|im| {
                                im.get("strokes")
                                    .and_then(|s| s.as_array())
                                    .map(|s| s.len() as i64)
                            })
                        })
                });
            let mut components = Vec::new();
            if let Some(comps) = obj.get("components").and_then(|v| v.as_array()) {
                for c in comps.iter().take(8) {
                    if let Some(cc) = c.get("character").and_then(|v| v.as_str()) {
                        let types = c
                            .get("type")
                            .or_else(|| c.get("types"))
                            .and_then(|v| v.as_array())
                            .map(|arr| {
                                arr.iter()
                                    .filter_map(|x| x.as_str().map(|s| s.to_string()))
                                    .collect::<Vec<_>>()
                            })
                            .unwrap_or_default();
                        let c_hint = c
                            .get("hint")
                            .and_then(|v| v.as_str())
                            .map(|s| s.trim().to_string())
                            .filter(|s| !s.is_empty());
                        components.push(RichCharacterComponent {
                            character: cc.to_string(),
                            types,
                            hint: c_hint,
                        });
                    }
                }
            }
            let mut top_words = Vec::new();
            let raw_top = obj
                .get("topWords")
                .or_else(|| obj.get("top_words"))
                .and_then(|v| v.as_array());
            if let Some(tws) = raw_top {
                for tw in tws.iter().take(8) {
                    let w = tw.get("word").and_then(|v| v.as_str()).unwrap_or("");
                    let g = tw
                        .get("gloss")
                        .or_else(|| tw.get("translation"))
                        .and_then(|v| v.as_str())
                        .unwrap_or("");
                    if !w.is_empty() {
                        top_words.push(RichTopWord {
                            word: w.to_string(),
                            reading: tw
                                .get("reading")
                                .or_else(|| tw.get("transliteration"))
                                .and_then(|v| v.as_str())
                                .map(|s| s.to_string()),
                            gloss: g.to_string(),
                        });
                    }
                }
            }

            if hint.is_none()
                && radical.is_none()
                && stroke_count.is_none()
                && components.is_empty()
                && top_words.is_empty()
            {
                return None;
            }
            Some(RichCharacterInfo {
                character: ch,
                hint,
                stroke_count,
                radical,
                components,
                top_words,
            })
        });

        let mut supplemental: Vec<RichSupplementalGroup> = Vec::new();
        if let Some(sup_arr) = raw.get("supplementalEntries").and_then(|v| v.as_array()) {
            for entry in sup_arr.iter().take(6) {
                let dict_name = entry
                    .get("dictionaryTitle")
                    .or_else(|| entry.get("dictionaryName"))
                    .or_else(|| entry.get("dictionary"))
                    .or_else(|| entry.get("source"))
                    .and_then(|v| v.as_str())
                    .unwrap_or("Dictionary")
                    .trim()
                    .to_string();
                let mut defs = Vec::new();
                if let Some(d_arr) = entry
                    .get("definitions")
                    .or_else(|| entry.get("glossary"))
                    .and_then(|v| v.as_array())
                {
                    for d in d_arr.iter().take(4) {
                        if let Some(s) = d.as_str().map(str::trim).filter(|s| !s.is_empty()) {
                            defs.push(s.chars().take(200).collect());
                        }
                    }
                }
                if defs.is_empty() {
                    continue;
                }
                if let Some(existing) = supplemental.iter_mut().find(|g| g.dictionary == dict_name) {
                    for d in defs {
                        if existing.definitions.len() < 4 && !existing.definitions.contains(&d) {
                            existing.definitions.push(d);
                        }
                    }
                } else if supplemental.len() < 3 {
                    supplemental.push(RichSupplementalGroup {
                        dictionary: dict_name,
                        definitions: defs,
                    });
                }
            }
        }

        let notes = vocabulary_id
            .filter(|&vid| vid > 0)
            .and_then(|vid| self.fetch_vocabulary_notes(vid));

        Ok(RichWordDetails {
            id,
            word,
            lang,
            reading,
            alternative_readings,
            other_forms,
            rank,
            frequency_score,
            system_tags,
            part_of_speech,
            definitions,
            senses,
            examples,
            origin,
            breakdown,
            character_info,
            supplemental,
            notes,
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
        let saved_sessions: Vec<SavedStudySessionSummary> = raw
            .get("savedSessions")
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
            saved_sessions,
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
        if let Some(ref sid) = req.saved_session_id {
            if !sid.trim().is_empty() {
                source_obj.insert(
                    "savedSessionId".to_string(),
                    Value::String(sid.trim().to_string()),
                );
            }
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
