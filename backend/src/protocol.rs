use serde::{Deserialize, Serialize};
use std::collections::HashMap;

// Inbound message types (QML -> Backend)
pub const MSG_IN_GET_STATE: i32 = 1;
pub const MSG_IN_SAVE_CONFIG: i32 = 2;
pub const MSG_IN_FETCH_LIBRARY: i32 = 3;
pub const MSG_IN_FETCH_CHAPTERS: i32 = 4;
pub const MSG_IN_OPEN_CHAPTER: i32 = 5;
pub const MSG_IN_DELETE_CHAPTER_CACHE: i32 = 6;
pub const MSG_IN_SAVE_VOCABULARY: i32 = 7;
pub const MSG_IN_EXPLAIN_CONTEXT: i32 = 8;
pub const MSG_IN_LOOKUP_ONLINE: i32 = 9;
pub const MSG_IN_UPDATE_PROGRESS: i32 = 10;
pub const MSG_IN_FLUSH_SYNC_QUEUE: i32 = 11;
pub const MSG_IN_CLAIM_PAIR_CODE: i32 = 12;
pub const MSG_IN_DISCONNECT_ACCOUNT: i32 = 13;
pub const MSG_IN_FETCH_STUDY_SUMMARY: i32 = 14;
pub const MSG_IN_START_STUDY_SESSION: i32 = 15;
pub const MSG_IN_SUBMIT_STUDY_REVIEW: i32 = 16;
pub const MSG_IN_FETCH_CHARACTER_PRACTICE: i32 = 17;
pub const MSG_IN_UPDATE_VOCAB_PROFICIENCY: i32 = 18;
pub const MSG_IN_GET_PAGE: i32 = 19;
pub const MSG_IN_DOWNLOAD_FULL_CHAPTER: i32 = 20;

// Outbound message types (Backend -> QML)
pub const MSG_OUT_STATE: i32 = 100;
pub const MSG_OUT_LIBRARY: i32 = 101;
pub const MSG_OUT_CHAPTERS: i32 = 102;
pub const MSG_OUT_CHAPTER_OPENED: i32 = 103;
pub const MSG_OUT_DOWNLOAD_PROGRESS: i32 = 104;
pub const MSG_OUT_VOCAB_UPDATED: i32 = 105;
pub const MSG_OUT_CONTEXT_EXPLANATION: i32 = 106;
pub const MSG_OUT_ONLINE_LOOKUP: i32 = 107;
pub const MSG_OUT_SYNC_STATUS: i32 = 108;
pub const MSG_OUT_PAIR_RESULT: i32 = 109;
pub const MSG_OUT_STUDY_SUMMARY: i32 = 110;
pub const MSG_OUT_STUDY_SESSION: i32 = 111;
pub const MSG_OUT_REVIEW_ACK: i32 = 112;
pub const MSG_OUT_CHARACTER_PRACTICE: i32 = 113;
pub const MSG_OUT_VOCAB_PROFICIENCY_ACK: i32 = 114;
pub const MSG_OUT_PAGE_READY: i32 = 115;
pub const MSG_OUT_THUMBNAIL_READY: i32 = 116;
#[allow(dead_code)]
pub const MSG_OUT_STYLUS_TOOL: i32 = 117;
pub const MSG_OUT_ERROR: i32 = 199;

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AppConfig {
    #[serde(default)]
    pub api_key: String,
    #[serde(default)]
    pub user_name: String,
    #[serde(default)]
    pub user_languages: Vec<String>,
    #[serde(default)]
    pub active_language: String,
    #[serde(default = "default_profile")]
    pub device_profile: String,
    #[serde(default = "default_direction")]
    pub reading_direction: String,
    #[serde(default = "default_true")]
    pub show_bubble_outlines: bool,
    #[serde(default)]
    pub grayscale: bool,
    #[serde(default)]
    pub device_id: String,
}

fn default_profile() -> String {
    "rmpp".to_string()
}

fn default_direction() -> String {
    "rtl".to_string()
}

fn default_true() -> bool {
    true
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PublicConfigView {
    pub has_api_key: bool,
    pub api_key_preview: String,
    pub user_name: String,
    pub user_languages: Vec<String>,
    pub active_language: String,
    pub device_profile: String,
    pub reading_direction: String,
    pub show_bubble_outlines: bool,
    pub grayscale: bool,
    pub device_id: String,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SaveConfigRequest {
    pub active_language: Option<String>,
    pub device_profile: Option<String>,
    pub reading_direction: Option<String>,
    pub show_bubble_outlines: Option<bool>,
    pub grayscale: Option<bool>,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ClaimPairCodeRequest {
    pub code: String,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct FetchLibraryRequest {
    pub scope: Option<String>,
    pub q: Option<String>,
    pub language: Option<String>,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct FetchChaptersRequest {
    pub series_id: i64,
    pub order: Option<String>,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct OpenChapterRequest {
    pub chapter_id: i64,
    pub force_refresh: Option<bool>,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct GetPageRequest {
    pub chapter_id: i64,
    pub page_index: usize,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DownloadFullChapterRequest {
    pub chapter_id: i64,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DeleteChapterCacheRequest {
    pub chapter_id: i64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SaveVocabularyRequest {
    pub chapter_id: i64,
    pub segment_id: Option<i64>,
    pub surface: String,
    pub lemma: Option<String>,
    pub entry_id: Option<i64>,
    pub lemma_entry_id: Option<i64>,
    pub language: String,
    pub proficiency: i32,
    pub vocabulary_id: Option<i64>,
    pub translation: Option<String>,
    pub notes: Option<String>,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ExplainContextRequest {
    pub language: String,
    pub text: String,
    pub char_start: i32,
    pub char_end: i32,
    pub question: Option<String>,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LookupOnlineRequest {
    pub language: String,
    pub text: String,
    #[serde(default)]
    pub vocabulary_id: Option<i64>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct UpdateProgressRequest {
    pub chapter_id: i64,
    pub page_index: i32,
    pub slice_index: i32,
    pub total_pages: i32,
    pub completed: Option<bool>,
    pub active_seconds: Option<i32>,
}

// Study, SRS, Character Practice & Word Practice requests

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct FetchStudySummaryRequest {
    pub language: Option<String>,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct StartStudySessionRequest {
    #[serde(default = "default_review_purpose")]
    pub purpose: String,
    pub language: String,
    pub mode: Option<String>,
    pub source_type: Option<String>,
    pub deck_id: Option<i64>,
    #[serde(default)]
    pub saved_session_id: Option<String>,
    pub vocabulary_ids: Option<Vec<i64>>,
    pub directions: Option<Vec<String>>,
    pub proficiency: Option<Vec<i32>>,
    pub unit_type: Option<String>,
    pub limit: Option<i32>,
}

fn default_review_purpose() -> String {
    "review".to_string()
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SubmitStudyReviewRequest {
    pub session_id: String,
    pub review_id: String,
    pub vocabulary_id: i64,
    pub direction: String,
    pub rating: String,
    pub duration_ms: Option<i64>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct QueuedStudyReview {
    pub session_id: String,
    pub review_id: String,
    pub vocabulary_id: i64,
    pub direction: String,
    pub rating: String,
    pub reviewed_at: String,
    pub duration_ms: Option<i64>,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct FetchCharacterPracticeRequest {
    pub language: String,
    pub source: Option<String>,
    pub limit: Option<i32>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct UpdateVocabProficiencyRequest {
    pub vocabulary_id: i64,
    pub proficiency: i32,
}

// Server API payloads (/v1/comics/*)

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ComicSeriesSummary {
    pub id: i64,
    pub title: String,
    pub title_en: Option<String>,
    pub language: String,
    pub is_user_upload: bool,
    pub saved: bool,
    pub chapter_count: i64,
    #[serde(default)]
    pub thumbnail_path: Option<String>,
    #[serde(default)]
    pub thumbnail_file_url: Option<String>,
    pub last_chapter_id: Option<i64>,
    pub last_chapter_title: Option<String>,
    pub last_episode_no: Option<i64>,
    pub last_page_index: Option<i64>,
    pub last_progressed_at: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ComicLibraryResponse {
    pub scope: String,
    pub items: Vec<ComicSeriesSummary>,
    pub limit: i64,
    pub offset: i64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ComicSeriesHeader {
    pub id: i64,
    pub title: String,
    pub title_en: Option<String>,
    pub language: String,
    pub is_user_upload: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ComicChapterSummary {
    pub id: i64,
    pub series_id: i64,
    pub title: Option<String>,
    pub title_en: Option<String>,
    pub episode_no: Option<i64>,
    pub language: String,
    pub status: String,
    pub page_count: i64,
    pub progress: Option<i64>,
    pub completed_at: Option<String>,
    pub last_progressed_at: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ComicChaptersResponse {
    pub series: ComicSeriesHeader,
    pub chapters: Vec<ComicChapterSummary>,
    pub limit: i64,
    pub offset: i64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ComicRect {
    pub x: f64,
    pub y: f64,
    pub w: f64,
    pub h: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ComicBubbleBox {
    pub x: Option<f64>,
    pub y: Option<f64>,
    pub w: Option<f64>,
    pub h: Option<f64>,
    pub px: ComicRect,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ComicToken {
    pub surface: String,
    pub lemma: Option<String>,
    pub entry_id: Option<i64>,
    pub lemma_entry_id: Option<i64>,
    pub reading: Option<String>,
    pub contextual_gloss: Option<String>,
    pub is_word_like: bool,
    pub char_start: Option<i32>,
    pub char_end: Option<i32>,
    pub proficiency: i32,
    pub vocabulary_id: Option<i64>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RawApiComicBubble {
    pub segment_id: i64,
    pub segment_index: Option<i32>,
    pub text: String,
    pub translation: Option<String>,
    pub writing_mode: Option<String>,
    #[serde(rename = "box")]
    pub box_rect: ComicBubbleBox,
    pub tokens: Vec<ComicToken>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RawApiComicPage {
    pub id: i64,
    pub page_index: i32,
    pub width: Option<u32>,
    pub height: Option<u32>,
    pub image_path: String,
    pub bubbles: Vec<RawApiComicBubble>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ComicDictionaryExample {
    pub text: String,
    pub translation: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ComicDictionaryEntry {
    pub id: i64,
    pub word: String,
    pub lang: String,
    pub reading: Option<String>,
    pub definitions: Vec<String>,
    pub part_of_speech: Vec<String>,
    pub rank: Option<i64>,
    pub proficiency: i32,
    pub vocabulary_id: Option<i64>,
    pub examples: Vec<ComicDictionaryExample>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ComicChapterMeta {
    pub id: i64,
    pub series_id: Option<i64>,
    pub title: Option<String>,
    pub title_en: Option<String>,
    pub episode_no: Option<i64>,
    pub language: String,
    pub translation_target: String,
    pub progress: Option<i32>,
    pub total_pages: i32,
    pub full_token_status: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RawApiComicPackage {
    pub chapter: ComicChapterMeta,
    pub pages: Vec<RawApiComicPage>,
    pub entries: HashMap<String, ComicDictionaryEntry>,
}

// Prepared reader payloads stored locally & sent to QML

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ReaderBubble {
    pub segment_id: i64,
    pub text: String,
    pub translation: Option<String>,
    pub writing_mode: Option<String>,
    pub x: f64,
    pub y: f64,
    pub w: f64,
    pub h: f64,
    pub tokens: Vec<ComicToken>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ReaderSlice {
    pub slice_index: usize,
    pub source_page_id: i64,
    pub source_page_index: i32,
    pub image_file_url: String,
    pub width: u32,
    pub height: u32,
    pub bubbles: Vec<ReaderBubble>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CachedChapterSummary {
    pub chapter_id: i64,
    pub series_id: Option<i64>,
    pub title: String,
    pub language: String,
    pub slice_count: usize,
    pub resume_slice_index: usize,
    pub cached_at_epoch_s: u64,
}

// Study / Character Practice payloads

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct StudyDeckSummary {
    pub deck_id: i64,
    pub title: String,
    pub language: String,
    pub unit_type: String,
    pub item_count: i64,
    pub due_count: i64,
    pub new_count: i64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct StudySourceSentence {
    pub text: String,
    pub translation: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SavedStudySessionSummary {
    pub id: String,
    pub title: String,
    #[serde(default)]
    pub description: Option<String>,
    pub language: String,
    pub unit_type: String,
    pub direction: String,
    pub review_mode: String,
    #[serde(default)]
    pub source_type: Option<String>,
    #[serde(default)]
    pub deck_id: Option<i64>,
    #[serde(default)]
    pub due_count: i64,
    #[serde(default)]
    pub new_count: i64,
    #[serde(default)]
    pub learning_count: i64,
    #[serde(default)]
    pub review_count: i64,
    #[serde(default)]
    pub last_studied_at: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct StudyCardCharacterInfo {
    #[serde(default)]
    pub hint: Option<String>,
    #[serde(default)]
    pub stroke_count: Option<i64>,
    #[serde(default)]
    pub radical: Option<String>,
    #[serde(default)]
    pub components: Vec<RichCharacterComponent>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct StudyCard {
    pub vocabulary_id: i64,
    pub direction: String,
    pub is_new: bool,
    pub due_at: Option<String>,
    pub unit_type: String,
    pub text: String,
    pub reading: Option<String>,
    #[serde(default)]
    pub alternative_readings: Vec<String>,
    #[serde(default)]
    pub other_forms: Vec<String>,
    pub translation: Option<String>,
    #[serde(default)]
    pub definitions: Vec<String>,
    #[serde(default)]
    pub part_of_speech: Vec<String>,
    #[serde(default)]
    pub rank: Option<i64>,
    #[serde(default)]
    pub system_tags: Vec<String>,
    #[serde(default)]
    pub notes: Option<String>,
    #[serde(default)]
    pub examples: Vec<RichWordExample>,
    #[serde(default)]
    pub character_info: Option<StudyCardCharacterInfo>,
    pub source_sentence: Option<StudySourceSentence>,
    pub proficiency: Option<i32>,
    #[serde(default)]
    pub fsrs_state: Option<String>,
    #[serde(default)]
    pub reps: i64,
    #[serde(default)]
    pub lapses: i64,
    #[serde(default)]
    pub stability: Option<f64>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PracticeCharacterWord {
    pub vocabulary_id: i64,
    pub text: String,
    pub reading: Option<String>,
    pub translation: Option<String>,
    pub proficiency: i32,
    pub is_due: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PracticeCharacterComponent {
    pub character: String,
    pub types: Vec<String>,
    pub hint: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PracticeCharacterItem {
    pub character: String,
    pub script: String,
    pub reading: Option<String>,
    pub gloss: Option<String>,
    pub hint: Option<String>,
    pub stroke_count: Option<i64>,
    pub components: Vec<PracticeCharacterComponent>,
    pub due_word_count: i64,
    pub learning_word_count: i64,
    pub lowest_proficiency: i32,
    pub words: Vec<PracticeCharacterWord>,
}

// Outbound messages to QML

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct StatePayload {
    pub config: PublicConfigView,
    pub cached_chapters: Vec<CachedChapterSummary>,
    pub pending_sync_count: usize,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PairResultPayload {
    pub ok: bool,
    pub device_name: Option<String>,
    pub user_name: Option<String>,
    pub languages: Vec<String>,
    pub error: Option<String>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct LibraryMessagePayload {
    pub scope: String,
    pub items: Vec<ComicSeriesSummary>,
    pub cached_chapter_ids: Vec<i64>,
    pub offline_only: bool,
    pub notice: Option<String>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ChaptersMessagePayload {
    pub series: ComicSeriesHeader,
    pub chapters: Vec<ComicChapterSummary>,
    pub cached_chapter_ids: Vec<i64>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DownloadProgressPayload {
    pub chapter_id: i64,
    pub done: usize,
    pub total: usize,
    pub stage: String,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct VocabUpdatedPayload {
    pub chapter_id: i64,
    pub entry_id: Option<i64>,
    pub lemma_entry_id: Option<i64>,
    pub surface: String,
    pub proficiency: i32,
    pub vocabulary_id: Option<i64>,
    pub queued: bool,
    pub pending_sync_count: usize,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ContextExplanationPayload {
    pub ok: bool,
    pub answer: Option<String>,
    pub error: Option<String>,
}

// Rich word details matching Lexirise Web's WordPopover tabs

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RichWordSense {
    pub translation: String,
    pub part_of_speech: Vec<String>,
    pub reading: Option<String>,
    pub labels: Vec<String>,
    pub notes: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RichWordExample {
    pub text: String,
    pub translation: String,
    pub reading: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RichBreakdownChar {
    pub text: String,
    pub entry_id: Option<i64>,
    pub is_word_like: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RichCharacterComponent {
    pub character: String,
    pub types: Vec<String>,
    pub hint: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RichTopWord {
    pub word: String,
    pub reading: Option<String>,
    pub gloss: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RichCharacterInfo {
    pub character: String,
    pub hint: Option<String>,
    pub stroke_count: Option<i64>,
    pub radical: Option<String>,
    pub components: Vec<RichCharacterComponent>,
    pub top_words: Vec<RichTopWord>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RichSupplementalGroup {
    pub dictionary: String,
    pub definitions: Vec<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RichWordDetails {
    pub id: i64,
    pub word: String,
    pub lang: String,
    pub reading: Option<String>,
    pub alternative_readings: Vec<String>,
    pub other_forms: Vec<String>,
    pub rank: Option<i64>,
    pub frequency_score: Option<f64>,
    pub system_tags: Vec<String>,
    pub part_of_speech: Vec<String>,
    pub definitions: Vec<String>,
    pub senses: Vec<RichWordSense>,
    pub examples: Vec<RichWordExample>,
    pub origin: Option<String>,
    pub breakdown: Vec<RichBreakdownChar>,
    pub character_info: Option<RichCharacterInfo>,
    pub supplemental: Vec<RichSupplementalGroup>,
    pub notes: Option<String>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct OnlineLookupPayload {
    pub ok: bool,
    pub surface: String,
    pub details: Option<RichWordDetails>,
    pub error: Option<String>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SyncStatusPayload {
    pub pending_count: usize,
    pub synced_count: usize,
    pub last_error: Option<String>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct StudySummaryPayload {
    pub language: Option<String>,
    pub languages: Vec<String>,
    pub due_count: i64,
    pub new_count: i64,
    pub reviewed_today: i64,
    pub today_card_count: i64,
    pub today_due_count: i64,
    pub today_new_count: i64,
    pub daily_new_limit: i64,
    pub remaining_new_today: i64,
    #[serde(default)]
    pub saved_sessions: Vec<SavedStudySessionSummary>,
    pub decks: Vec<StudyDeckSummary>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct StudySessionPayload {
    pub purpose: String,
    pub session_id: String,
    pub mode: String,
    pub language: String,
    pub cards: Vec<StudyCard>,
    pub empty_message: Option<String>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ReviewAckPayload {
    pub review_id: String,
    pub vocabulary_id: i64,
    pub queued_offline: bool,
    pub pending_sync_count: usize,
    pub next_due_at: Option<String>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct CharacterPracticePayload {
    pub language: String,
    pub source: String,
    pub characters: Vec<PracticeCharacterItem>,
    pub total_candidates: i64,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct VocabProficiencyAckPayload {
    pub vocabulary_id: i64,
    pub proficiency: i32,
    pub queued_offline: bool,
    pub pending_sync_count: usize,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CachedChapterMeta {
    pub chapter_id: i64,
    pub series_id: Option<i64>,
    pub title: String,
    pub language: String,
    pub total_pages: usize,
    pub cached_pages: Vec<usize>,
    pub resume_page_index: usize,
    pub cached_at_epoch_s: u64,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ChapterOpenedPayload {
    pub chapter: ComicChapterMeta,
    pub total_pages: usize,
    pub current_page_index: usize,
    pub cached_page_count: usize,
    pub is_webtoon: bool,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PageReadyPayload {
    pub chapter_id: i64,
    pub page_index: usize,
    pub total_pages: usize,
    pub cached_page_count: usize,
    pub slices: Vec<ReaderSlice>,
    pub entries: HashMap<String, ComicDictionaryEntry>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ThumbnailReadyPayload {
    pub series_id: i64,
    pub file_url: String,
}

#[allow(dead_code)]
#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct StylusToolPayload {
    pub tool: String,
    pub touching: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub nx: Option<f64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub ny: Option<f64>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ErrorPayload {
    pub code: String,
    pub message: String,
}
