mod api;
mod appload;
mod config;
mod protocol;
mod slicer;
mod store;
mod stylus;

use crate::api::{claim_device_link_code, LexiriseClient};
use crate::appload::{
    AppLoadConnection, AppLoadMessage, AppLoadSender, MAX_SAFE_OUTBOUND_BYTES,
    MSG_SYSTEM_LOST_COORDINATOR, MSG_SYSTEM_NEW_COORDINATOR, MSG_SYSTEM_TERMINATE,
};
use crate::config::{
    apply_config_patch, detect_device_model, disconnect_account, load_or_init_config,
    normalize_config, resolve_data_dir, save_config, screen_profile, to_public_view,
};
use crate::protocol::{
    AppConfig, ChapterOpenedPayload, ChaptersMessagePayload, ClaimPairCodeRequest,
    ContextExplanationPayload, DeleteChapterCacheRequest, DownloadFullChapterRequest,
    DownloadProgressPayload, ErrorPayload, ExplainContextRequest, FetchChaptersRequest,
    FetchCharacterPracticeRequest, FetchLibraryRequest, FetchStudySummaryRequest, GetPageRequest,
    LibraryMessagePayload, LookupOnlineRequest, OnlineLookupPayload, OpenChapterRequest,
    PageReadyPayload, PairResultPayload, QueuedStudyReview, RawApiComicPackage, ReaderSlice,
    ReviewAckPayload, RichWordDetails, SaveConfigRequest, SaveVocabularyRequest,
    StartStudySessionRequest, StatePayload, SubmitStudyReviewRequest, SyncStatusPayload,
    ThumbnailReadyPayload,
    UpdateProgressRequest, UpdateVocabProficiencyRequest, VocabProficiencyAckPayload,
    VocabUpdatedPayload, MSG_IN_CLAIM_PAIR_CODE, MSG_IN_DELETE_CHAPTER_CACHE,
    MSG_IN_DISCONNECT_ACCOUNT, MSG_IN_DOWNLOAD_FULL_CHAPTER, MSG_IN_EXPLAIN_CONTEXT,
    MSG_IN_FETCH_CHAPTERS, MSG_IN_FETCH_CHARACTER_PRACTICE, MSG_IN_FETCH_LIBRARY,
    MSG_IN_FETCH_STUDY_SUMMARY, MSG_IN_FLUSH_SYNC_QUEUE, MSG_IN_GET_PAGE, MSG_IN_GET_STATE,
    MSG_IN_LOOKUP_ONLINE, MSG_IN_OPEN_CHAPTER, MSG_IN_SAVE_CONFIG, MSG_IN_SAVE_VOCABULARY,
    MSG_IN_START_STUDY_SESSION, MSG_IN_SUBMIT_STUDY_REVIEW, MSG_IN_UPDATE_PROGRESS,
    MSG_IN_UPDATE_VOCAB_PROFICIENCY, MSG_OUT_CHAPTERS, MSG_OUT_CHAPTER_OPENED,
    MSG_OUT_CHARACTER_PRACTICE, MSG_OUT_CONTEXT_EXPLANATION, MSG_OUT_DOWNLOAD_PROGRESS,
    MSG_OUT_ERROR, MSG_OUT_LIBRARY, MSG_OUT_ONLINE_LOOKUP, MSG_OUT_PAGE_READY,
    MSG_OUT_PAIR_RESULT, MSG_OUT_REVIEW_ACK, MSG_OUT_STATE, MSG_OUT_STUDY_SESSION,
    MSG_OUT_STUDY_SUMMARY, MSG_OUT_SYNC_STATUS, MSG_OUT_THUMBNAIL_READY,
    MSG_OUT_VOCAB_PROFICIENCY_ACK, MSG_OUT_VOCAB_UPDATED,
};
use crate::slicer::prepare_page_slices;
use crate::store::{extract_entries_for_slices, now_rfc3339_utc, LocalStore, QueuedMutation};
use anyhow::{Context, Result};
use std::collections::{HashMap, HashSet};
use std::env;
use std::path::PathBuf;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;

const PREFETCH_AHEAD: usize = 3;
const MAX_LIBRARY_ITEMS_IPC: usize = 36;
const MAX_CHAPTERS_IPC: usize = 120;

struct SharedState {
    data_dir: PathBuf,
    config: Mutex<AppConfig>,
    store: Mutex<LocalStore>,
    /// In-memory cache of the currently active chapter's RawApiComicPackage so flipping pages never re-parses JSON.
    active_package: Mutex<Option<Arc<RawApiComicPackage>>>,
    /// Tracks (chapter_id, page_index) currently being downloaded so prefetch never duplicates work.
    in_flight_pages: Mutex<HashSet<(i64, usize)>>,
    /// Tracks series_ids whose thumbnails are currently downloading.
    in_flight_thumbs: Mutex<HashSet<i64>>,
    /// In-memory cache of enriched dictionary lookups so re-tapping a word is instant.
    word_details_cache: Mutex<HashMap<String, RichWordDetails>>,
    /// Incremented whenever a new chapter opens so stale prefetch workers stop immediately.
    chapter_gen: AtomicU64,
}

impl SharedState {
    fn snapshot_config(&self) -> AppConfig {
        self.config.lock().expect("config lock").clone()
    }

    fn build_state_payload(&self) -> StatePayload {
        let cfg = self.snapshot_config();
        let store = self.store.lock().expect("store lock");
        let mut cached = store.list_cached_chapters();
        cached.truncate(40);
        StatePayload {
            config: to_public_view(&cfg),
            cached_chapters: cached,
            pending_sync_count: store.pending_count(),
        }
    }

    fn get_or_load_package(&self, chapter_id: i64) -> Option<Arc<RawApiComicPackage>> {
        if let Some(pkg) = self.active_package.lock().expect("pkg lock").as_ref() {
            if pkg.chapter.id == chapter_id {
                return Some(Arc::clone(pkg));
            }
        }
        let loaded = self
            .store
            .lock()
            .expect("store lock")
            .load_chapter_package(chapter_id)
            .ok()
            .flatten()?;
        let arc = Arc::new(loaded);
        *self.active_package.lock().expect("pkg lock") = Some(Arc::clone(&arc));
        Some(arc)
    }

    fn set_active_package(&self, pkg: Arc<RawApiComicPackage>) {
        *self.active_package.lock().expect("pkg lock") = Some(pkg);
    }
}

fn main() -> Result<()> {
    let _ = rustls_rustcrypto::provider().install_default();

    let args: Vec<String> = env::args().collect();
    if args.len() < 2 {
        eprintln!("Usage: {} <appload-unix-socket>", args[0]);
        std::process::exit(1);
    }

    if args[1] == "--version" {
        println!("lexirise-remarkable-backend {}", env!("CARGO_PKG_VERSION"));
        return Ok(());
    }

    let data_dir = resolve_data_dir();
    let cfg = load_or_init_config(&data_dir)?;
    let store = LocalStore::new(data_dir.clone())?;
    let state = Arc::new(SharedState {
        data_dir,
        config: Mutex::new(cfg),
        store: Mutex::new(store),
        active_package: Mutex::new(None),
        in_flight_pages: Mutex::new(HashSet::new()),
        in_flight_thumbs: Mutex::new(HashSet::new()),
        word_details_cache: Mutex::new(HashMap::new()),
        chapter_gen: AtomicU64::new(1),
    });

    let conn = AppLoadConnection::connect(&args[1])
        .with_context(|| format!("failed to connect to AppLoad socket {}", args[1]))?;
    let sender = conn.sender();

    // Passively watch hardware Marker Plus eraser/pen flip without grabbing evdev.
    stylus::spawn_marker_watcher(sender.clone());

    let mut scratch = vec![0u8; 64 * 1024];
    while let Some(msg) = conn.recv(&mut scratch)? {
        if msg.msg_type == MSG_SYSTEM_TERMINATE {
            break;
        }
        dispatch_message(Arc::clone(&state), sender.clone(), msg);
    }

    Ok(())
}

fn send_error(sender: &AppLoadSender, code: &str, message: impl Into<String>) {
    let _ = sender.send_json(
        MSG_OUT_ERROR,
        &ErrorPayload {
            code: code.to_string(),
            message: message.into(),
        },
    );
}

fn dispatch_message(state: Arc<SharedState>, sender: AppLoadSender, msg: AppLoadMessage) {
    match msg.msg_type {
        MSG_SYSTEM_NEW_COORDINATOR | MSG_IN_GET_STATE => {
            let payload = state.build_state_payload();
            let _ = sender.send_json(MSG_OUT_STATE, &payload);
            let st = Arc::clone(&state);
            let tx = sender.clone();
            thread::spawn(move || {
                flush_queue(&st, &tx, false);
                refresh_account_languages(&st, &tx);
            });
        }
        MSG_SYSTEM_LOST_COORDINATOR => {}
        MSG_IN_SAVE_CONFIG => match serde_json::from_str::<SaveConfigRequest>(&msg.contents) {
            Ok(patch) => {
                let save_res = {
                    let mut cfg = state.config.lock().expect("config lock");
                    apply_config_patch(&mut cfg, patch);
                    save_config(&state.data_dir, &cfg)
                };
                if let Err(err) = save_res {
                    send_error(&sender, "config_save_failed", err.to_string());
                    return;
                }
                let payload = state.build_state_payload();
                let _ = sender.send_json(MSG_OUT_STATE, &payload);
            }
            Err(err) => send_error(&sender, "bad_request", format!("Invalid config: {err}")),
        },
        MSG_IN_CLAIM_PAIR_CODE => {
            match serde_json::from_str::<ClaimPairCodeRequest>(&msg.contents) {
                Ok(req) => {
                    thread::spawn(move || handle_claim_pair_code(&state, &sender, req));
                }
                Err(err) => send_error(&sender, "bad_request", format!("Invalid code: {err}")),
            }
        }
        MSG_IN_DISCONNECT_ACCOUNT => {
            let save_res = {
                let mut cfg = state.config.lock().expect("config lock");
                disconnect_account(&mut cfg);
                save_config(&state.data_dir, &cfg)
            };
            if let Err(err) = save_res {
                send_error(&sender, "disconnect_failed", err.to_string());
                return;
            }
            let payload = state.build_state_payload();
            let _ = sender.send_json(MSG_OUT_STATE, &payload);
        }
        MSG_IN_FETCH_LIBRARY => {
            let req = serde_json::from_str::<FetchLibraryRequest>(&msg.contents).unwrap_or(
                FetchLibraryRequest {
                    scope: Some("library".to_string()),
                    q: None,
                    language: None,
                },
            );
            thread::spawn(move || handle_fetch_library(Arc::clone(&state), sender, req));
        }
        MSG_IN_FETCH_CHAPTERS => {
            match serde_json::from_str::<FetchChaptersRequest>(&msg.contents) {
                Ok(req) => {
                    thread::spawn(move || handle_fetch_chapters(&state, &sender, req));
                }
                Err(err) => send_error(&sender, "bad_request", format!("Invalid request: {err}")),
            }
        }
        MSG_IN_OPEN_CHAPTER => match serde_json::from_str::<OpenChapterRequest>(&msg.contents) {
            Ok(req) => {
                thread::spawn(move || handle_open_chapter(Arc::clone(&state), sender, req));
            }
            Err(err) => send_error(&sender, "bad_request", format!("Invalid request: {err}")),
        },
        MSG_IN_GET_PAGE => match serde_json::from_str::<GetPageRequest>(&msg.contents) {
            Ok(req) => {
                thread::spawn(move || handle_get_page(Arc::clone(&state), sender, req));
            }
            Err(err) => send_error(&sender, "bad_request", format!("Invalid page request: {err}")),
        },
        MSG_IN_DOWNLOAD_FULL_CHAPTER => {
            match serde_json::from_str::<DownloadFullChapterRequest>(&msg.contents) {
                Ok(req) => {
                    thread::spawn(move || {
                        handle_download_full_chapter(Arc::clone(&state), sender, req)
                    });
                }
                Err(err) => send_error(&sender, "bad_request", format!("Invalid request: {err}")),
            }
        }
        MSG_IN_DELETE_CHAPTER_CACHE => {
            match serde_json::from_str::<DeleteChapterCacheRequest>(&msg.contents) {
                Ok(req) => {
                    let res = state
                        .store
                        .lock()
                        .expect("store lock")
                        .delete_chapter(req.chapter_id);
                    if let Err(err) = res {
                        send_error(&sender, "cache_delete_failed", err.to_string());
                    }
                    let payload = state.build_state_payload();
                    let _ = sender.send_json(MSG_OUT_STATE, &payload);
                }
                Err(err) => send_error(&sender, "bad_request", format!("Invalid request: {err}")),
            }
        }
        MSG_IN_SAVE_VOCABULARY => {
            match serde_json::from_str::<SaveVocabularyRequest>(&msg.contents) {
                Ok(req) => {
                    thread::spawn(move || handle_save_vocabulary(&state, &sender, req));
                }
                Err(err) => send_error(&sender, "bad_request", format!("Invalid vocab: {err}")),
            }
        }
        MSG_IN_EXPLAIN_CONTEXT => {
            match serde_json::from_str::<ExplainContextRequest>(&msg.contents) {
                Ok(req) => {
                    thread::spawn(move || handle_explain_context(&state, &sender, req));
                }
                Err(err) => send_error(&sender, "bad_request", format!("Invalid request: {err}")),
            }
        }
        MSG_IN_LOOKUP_ONLINE => {
            match serde_json::from_str::<LookupOnlineRequest>(&msg.contents) {
                Ok(req) => {
                    thread::spawn(move || handle_lookup_online(&state, &sender, req));
                }
                Err(err) => send_error(&sender, "bad_request", format!("Invalid request: {err}")),
            }
        }
        MSG_IN_UPDATE_PROGRESS => {
            match serde_json::from_str::<UpdateProgressRequest>(&msg.contents) {
                Ok(req) => {
                    thread::spawn(move || handle_update_progress(&state, &sender, req));
                }
                Err(err) => send_error(&sender, "bad_request", format!("Invalid progress: {err}")),
            }
        }
        MSG_IN_FLUSH_SYNC_QUEUE => {
            thread::spawn(move || flush_queue(&state, &sender, true));
        }
        MSG_IN_FETCH_STUDY_SUMMARY => {
            let req = serde_json::from_str::<FetchStudySummaryRequest>(&msg.contents)
                .unwrap_or(FetchStudySummaryRequest { language: None });
            thread::spawn(move || handle_fetch_study_summary(&state, &sender, req));
        }
        MSG_IN_START_STUDY_SESSION => {
            match serde_json::from_str::<StartStudySessionRequest>(&msg.contents) {
                Ok(req) => {
                    thread::spawn(move || handle_start_study_session(&state, &sender, req));
                }
                Err(err) => send_error(&sender, "bad_request", format!("Invalid session: {err}")),
            }
        }
        MSG_IN_SUBMIT_STUDY_REVIEW => {
            match serde_json::from_str::<SubmitStudyReviewRequest>(&msg.contents) {
                Ok(req) => {
                    thread::spawn(move || handle_submit_study_review(&state, &sender, req));
                }
                Err(err) => send_error(&sender, "bad_request", format!("Invalid review: {err}")),
            }
        }
        MSG_IN_FETCH_CHARACTER_PRACTICE => {
            match serde_json::from_str::<FetchCharacterPracticeRequest>(&msg.contents) {
                Ok(req) => {
                    thread::spawn(move || handle_fetch_character_practice(&state, &sender, req));
                }
                Err(err) => send_error(&sender, "bad_request", format!("Invalid request: {err}")),
            }
        }
        MSG_IN_UPDATE_VOCAB_PROFICIENCY => {
            match serde_json::from_str::<UpdateVocabProficiencyRequest>(&msg.contents) {
                Ok(req) => {
                    thread::spawn(move || handle_update_vocab_proficiency(&state, &sender, req));
                }
                Err(err) => send_error(&sender, "bad_request", format!("Invalid request: {err}")),
            }
        }
        other => {
            eprintln!("Unknown AppLoad message type: {other}");
        }
    }
}

fn refresh_account_languages(state: &SharedState, sender: &AppLoadSender) {
    let cfg = state.snapshot_config();
    if cfg.api_key.trim().is_empty() {
        return;
    }
    let Ok(client) = LexiriseClient::from_config(&cfg) else {
        return;
    };
    let Ok(langs) = client.fetch_user_languages() else {
        return;
    };
    if langs.is_empty() {
        return;
    }
    let changed = {
        let mut guard = state.config.lock().expect("config lock");
        let prev = guard.user_languages.clone();
        guard.user_languages = langs;
        normalize_config(&mut guard);
        if prev != guard.user_languages {
            let _ = save_config(&state.data_dir, &guard);
            true
        } else {
            false
        }
    };
    if changed {
        let payload = state.build_state_payload();
        let _ = sender.send_json(MSG_OUT_STATE, &payload);
    }
}

fn handle_claim_pair_code(
    state: &SharedState,
    sender: &AppLoadSender,
    req: ClaimPairCodeRequest,
) {
    let model = detect_device_model();
    match claim_device_link_code(&req.code, &model) {
        Ok(claimed) => {
            let save_res = {
                let mut cfg = state.config.lock().expect("config lock");
                cfg.api_key = claimed.api_key;
                cfg.user_name = claimed.user.name.clone();
                cfg.user_languages = claimed.user.languages.clone();
                if let Some(first) = cfg.user_languages.first() {
                    cfg.active_language = first.clone();
                }
                normalize_config(&mut cfg);
                save_config(&state.data_dir, &cfg)
            };
            if let Err(err) = save_res {
                let _ = sender.send_json(
                    MSG_OUT_PAIR_RESULT,
                    &PairResultPayload {
                        ok: false,
                        device_name: None,
                        user_name: None,
                        languages: Vec::new(),
                        error: Some(format!("Paired, but could not save config: {err}")),
                    },
                );
                return;
            }
            let state_payload = state.build_state_payload();
            let _ = sender.send_json(MSG_OUT_STATE, &state_payload);
            let _ = sender.send_json(
                MSG_OUT_PAIR_RESULT,
                &PairResultPayload {
                    ok: true,
                    device_name: Some(claimed.device_name),
                    user_name: Some(claimed.user.name),
                    languages: claimed.user.languages,
                    error: None,
                },
            );
        }
        Err(err) => {
            let _ = sender.send_json(
                MSG_OUT_PAIR_RESULT,
                &PairResultPayload {
                    ok: false,
                    device_name: None,
                    user_name: None,
                    languages: Vec::new(),
                    error: Some(err.to_string()),
                },
            );
        }
    }
}

fn handle_fetch_library(state: Arc<SharedState>, sender: AppLoadSender, req: FetchLibraryRequest) {
    let cfg = state.snapshot_config();
    let scope = req
        .scope
        .as_deref()
        .filter(|s| matches!(*s, "library" | "catalog"))
        .unwrap_or("library");

    let cached_ids = state.store.lock().expect("store lock").cached_chapter_ids();

    let attach_cached_thumbs = |items: &mut Vec<crate::protocol::ComicSeriesSummary>| -> Vec<i64> {
        let store = state.store.lock().expect("store lock");
        let mut missing = Vec::new();
        for item in items.iter_mut() {
            if let Some(url) = store.thumbnail_file_url(item.id) {
                item.thumbnail_file_url = Some(url);
            } else {
                missing.push(item.id);
            }
        }
        missing
    };

    let client = match LexiriseClient::from_config(&cfg) {
        Ok(c) => c,
        Err(err) => {
            let mut cached = state.store.lock().expect("store lock").load_library_cache();
            cached.truncate(MAX_LIBRARY_ITEMS_IPC);
            attach_cached_thumbs(&mut cached);
            let _ = sender.send_json(
                MSG_OUT_LIBRARY,
                &LibraryMessagePayload {
                    scope: scope.to_string(),
                    items: cached,
                    cached_chapter_ids: cached_ids,
                    offline_only: true,
                    notice: Some(err.to_string()),
                },
            );
            return;
        }
    };

    match client.fetch_library(scope, req.q.as_deref(), req.language.as_deref()) {
        Ok(mut res) => {
            res.items.truncate(MAX_LIBRARY_ITEMS_IPC);
            let missing_thumbs = attach_cached_thumbs(&mut res.items);
            if scope == "library" && req.q.as_deref().unwrap_or("").trim().is_empty() {
                let _ = state
                    .store
                    .lock()
                    .expect("store lock")
                    .save_library_cache(&res.items);
            }
            let _ = sender.send_json(
                MSG_OUT_LIBRARY,
                &LibraryMessagePayload {
                    scope: res.scope,
                    items: res.items,
                    cached_chapter_ids: cached_ids,
                    offline_only: false,
                    notice: None,
                },
            );
            if !missing_thumbs.is_empty() {
                spawn_thumbnail_downloads(state, sender, missing_thumbs);
            }
        }
        Err(err) => {
            let mut cached = state.store.lock().expect("store lock").load_library_cache();
            cached.truncate(MAX_LIBRARY_ITEMS_IPC);
            attach_cached_thumbs(&mut cached);
            let _ = sender.send_json(
                MSG_OUT_LIBRARY,
                &LibraryMessagePayload {
                    scope: scope.to_string(),
                    items: cached,
                    cached_chapter_ids: cached_ids,
                    offline_only: true,
                    notice: Some(format!("Offline mode: {err}")),
                },
            );
        }
    }
}

fn spawn_thumbnail_downloads(
    state: Arc<SharedState>,
    sender: AppLoadSender,
    series_ids: Vec<i64>,
) {
    let queue: Arc<Mutex<Vec<i64>>> = Arc::new(Mutex::new(series_ids));
    let worker_count = 4;
    for _ in 0..worker_count {
        let st = Arc::clone(&state);
        let tx = sender.clone();
        let q = Arc::clone(&queue);
        thread::spawn(move || loop {
            let next_id = {
                let mut guard = q.lock().expect("thumb queue");
                guard.pop()
            };
            let Some(series_id) = next_id else {
                break;
            };
            {
                let mut inflight = st.in_flight_thumbs.lock().expect("inflight thumbs");
                if !inflight.insert(series_id) {
                    continue;
                }
            }

            let cfg = st.snapshot_config();
            if let Ok(client) = LexiriseClient::from_config(&cfg) {
                if let Ok(bytes) = client.download_series_thumbnail(series_id, cfg.grayscale) {
                    let saved_url = {
                        st.store
                            .lock()
                            .expect("store lock")
                            .save_thumbnail(series_id, &bytes)
                            .ok()
                    };
                    if let Some(file_url) = saved_url {
                        let _ = tx.send_json(
                            MSG_OUT_THUMBNAIL_READY,
                            &ThumbnailReadyPayload {
                                series_id,
                                file_url,
                            },
                        );
                    }
                }
            }

            st.in_flight_thumbs
                .lock()
                .expect("inflight thumbs")
                .remove(&series_id);
        });
    }
}

fn handle_fetch_chapters(state: &SharedState, sender: &AppLoadSender, req: FetchChaptersRequest) {
    let cfg = state.snapshot_config();
    let client = match LexiriseClient::from_config(&cfg) {
        Ok(c) => c,
        Err(err) => {
            send_error(sender, "not_configured", err.to_string());
            return;
        }
    };

    let order = req
        .order
        .as_deref()
        .filter(|o| matches!(*o, "asc" | "desc"))
        .unwrap_or("asc");

    match client.fetch_chapters(req.series_id, order) {
        Ok(mut res) => {
            res.chapters.truncate(MAX_CHAPTERS_IPC);
            let cached_ids = state.store.lock().expect("store lock").cached_chapter_ids();
            let _ = sender.send_json(
                MSG_OUT_CHAPTERS,
                &ChaptersMessagePayload {
                    series: res.series,
                    chapters: res.chapters,
                    cached_chapter_ids: cached_ids,
                },
            );
        }
        Err(err) => send_error(sender, "chapters_failed", err.to_string()),
    }
}

/// Ensures a single page is downloaded and sliced on disk, returning its slices and cached count.
fn ensure_page_ready(
    state: &SharedState,
    pkg: &RawApiComicPackage,
    page_index: usize,
) -> Result<(Vec<ReaderSlice>, usize)> {
    let chapter_id = pkg.chapter.id;
    let cached_hit = {
        let store = state.store.lock().expect("store lock");
        match store.load_prepared_page(chapter_id, page_index) {
            Ok(Some(slices)) => {
                let cached_count = store
                    .load_chapter_meta(chapter_id)
                    .map(|m| m.cached_pages.len())
                    .unwrap_or(1);
                Some((slices, cached_count))
            }
            _ => None,
        }
    };
    if let Some(hit) = cached_hit {
        return Ok(hit);
    }

    let Some(page) = pkg.pages.get(page_index) else {
        anyhow::bail!("Page {page_index} out of range");
    };

    let cfg = state.snapshot_config();
    let client = LexiriseClient::from_config(&cfg)?;
    let profile = screen_profile(&cfg.device_profile);
    let pages_dir = state
        .store
        .lock()
        .expect("store lock")
        .chapter_pages_dir(chapter_id);

    let image_bytes =
        client.download_page_image(&page.image_path, profile.max_width, cfg.grayscale)?;
    let slices = prepare_page_slices(page, &image_bytes, &pages_dir, 0, profile.aspect_ratio)?;
    let cached_count = state
        .store
        .lock()
        .expect("store lock")
        .save_prepared_page(chapter_id, page_index, &slices)?;
    Ok((slices, cached_count))
}

/// Builds a PageReadyPayload guaranteed to fit well under AppLoad's MAX_MESSAGE_LENGTH.
fn build_bounded_page_payload(
    pkg: &RawApiComicPackage,
    page_index: usize,
    slices: Vec<ReaderSlice>,
    cached_page_count: usize,
) -> PageReadyPayload {
    let mut entries = extract_entries_for_slices(&slices, &pkg.entries);
    let mut payload = PageReadyPayload {
        chapter_id: pkg.chapter.id,
        page_index,
        total_pages: pkg.pages.len(),
        cached_page_count,
        slices,
        entries: HashMap::new(),
    };
    payload.entries = entries.clone();

    let safe_budget = MAX_SAFE_OUTBOUND_BYTES - 4_096;
    if serde_json::to_string(&payload)
        .map(|s| s.len())
        .unwrap_or(0)
        <= safe_budget
    {
        return payload;
    }

    // Pass 1: drop example sentences from dictionary entries to shrink payload.
    for entry in entries.values_mut() {
        entry.examples.clear();
        entry.definitions.truncate(3);
    }
    payload.entries = entries.clone();
    if serde_json::to_string(&payload)
        .map(|s| s.len())
        .unwrap_or(0)
        <= safe_budget
    {
        return payload;
    }

    // Pass 2: trim definitions to top 1 if a page has an extraordinary number of bubbles.
    for entry in entries.values_mut() {
        entry.definitions.truncate(1);
    }
    payload.entries = entries;
    payload
}

fn spawn_prefetch_pages(
    state: Arc<SharedState>,
    sender: AppLoadSender,
    pkg: Arc<RawApiComicPackage>,
    center_page: usize,
    gen: u64,
) {
    let total = pkg.pages.len();
    let chapter_id = pkg.chapter.id;
    let mut targets = Vec::new();
    for offset in 1..=PREFETCH_AHEAD {
        if center_page + offset < total {
            targets.push(center_page + offset);
        }
    }
    if center_page > 0 {
        targets.push(center_page - 1);
    }

    for page_idx in targets {
        // Skip if already cached or currently downloading.
        let already_cached = state
            .store
            .lock()
            .expect("store lock")
            .load_prepared_page(chapter_id, page_idx)
            .ok()
            .flatten()
            .is_some();
        if already_cached {
            continue;
        }
        {
            let mut inflight = state.in_flight_pages.lock().expect("inflight pages");
            if !inflight.insert((chapter_id, page_idx)) {
                continue;
            }
        }

        let st = Arc::clone(&state);
        let tx = sender.clone();
        let pkg_clone = Arc::clone(&pkg);
        thread::spawn(move || {
            if st.chapter_gen.load(Ordering::Relaxed) == gen {
                if let Ok((slices, cached_count)) = ensure_page_ready(&st, &pkg_clone, page_idx) {
                    if st.chapter_gen.load(Ordering::Relaxed) == gen {
                        let payload = build_bounded_page_payload(
                            &pkg_clone,
                            page_idx,
                            slices,
                            cached_count,
                        );
                        let _ = tx.send_json(MSG_OUT_PAGE_READY, &payload);
                    }
                }
            }
            st.in_flight_pages
                .lock()
                .expect("inflight pages")
                .remove(&(chapter_id, page_idx));
        });
    }
}

fn handle_open_chapter(state: Arc<SharedState>, sender: AppLoadSender, req: OpenChapterRequest) {
    let gen = state.chapter_gen.fetch_add(1, Ordering::Relaxed) + 1;
    let force_refresh = req.force_refresh.unwrap_or(false);

    let _ = sender.send_json(
        MSG_OUT_DOWNLOAD_PROGRESS,
        &DownloadProgressPayload {
            chapter_id: req.chapter_id,
            done: 0,
            total: 2,
            stage: "Loading chapter metadata...".to_string(),
        },
    );

    let pkg: Arc<RawApiComicPackage> = if !force_refresh {
        if let Some(cached_pkg) = state.get_or_load_package(req.chapter_id) {
            cached_pkg
        } else {
            match fetch_and_store_package(&state, req.chapter_id) {
                Ok(p) => p,
                Err(err) => {
                    send_error(&sender, "chapter_download_failed", err.to_string());
                    return;
                }
            }
        }
    } else {
        let _ = state
            .store
            .lock()
            .expect("store lock")
            .delete_chapter(req.chapter_id);
        match fetch_and_store_package(&state, req.chapter_id) {
            Ok(p) => p,
            Err(err) => {
                send_error(&sender, "chapter_download_failed", err.to_string());
                return;
            }
        }
    };

    if pkg.pages.is_empty() {
        send_error(&sender, "chapter_empty", "This chapter has no image pages yet.");
        return;
    }

    let meta = state
        .store
        .lock()
        .expect("store lock")
        .load_chapter_meta(req.chapter_id);
    let start_page = meta
        .as_ref()
        .map(|m| m.resume_page_index)
        .unwrap_or_else(|| pkg.chapter.progress.unwrap_or(0).max(0) as usize)
        .min(pkg.pages.len().saturating_sub(1));

    let _ = sender.send_json(
        MSG_OUT_DOWNLOAD_PROGRESS,
        &DownloadProgressPayload {
            chapter_id: req.chapter_id,
            done: 1,
            total: 2,
            stage: format!("Opening page {}...", start_page + 1),
        },
    );

    let (slices, cached_count) = match ensure_page_ready(&state, &pkg, start_page) {
        Ok(res) => res,
        Err(err) => {
            send_error(
                &sender,
                "page_download_failed",
                format!("Could not load page {}: {err}", start_page + 1),
            );
            return;
        }
    };

    let is_webtoon = slices.len() > 1
        || pkg
            .pages
            .iter()
            .skip(start_page)
            .take(3)
            .any(|p| match (p.width, p.height) {
                (Some(w), Some(h)) if w > 0 => (h as f64 / w as f64) > 1.75,
                _ => false,
            });

    // 1. Send tiny ChapterOpened header (< 1 KB) -> immediately opens Reader UI!
    let _ = sender.send_json(
        MSG_OUT_CHAPTER_OPENED,
        &ChapterOpenedPayload {
            chapter: pkg.chapter.clone(),
            total_pages: pkg.pages.len(),
            current_page_index: start_page,
            cached_page_count: cached_count,
            is_webtoon,
        },
    );

    // 2. Send starting page slices & page-scoped dictionary entries (< 48 KB).
    let page_payload = build_bounded_page_payload(&pkg, start_page, slices, cached_count);
    let _ = sender.send_json(MSG_OUT_PAGE_READY, &page_payload);

    // 3. Refresh state list & prefetch next pages in parallel without blocking!
    let state_payload = state.build_state_payload();
    let _ = sender.send_json(MSG_OUT_STATE, &state_payload);
    spawn_prefetch_pages(state, sender, pkg, start_page, gen);
}

fn fetch_and_store_package(
    state: &SharedState,
    chapter_id: i64,
) -> Result<Arc<RawApiComicPackage>> {
    let cfg = state.snapshot_config();
    let client = LexiriseClient::from_config(&cfg)?;
    let pkg = client.fetch_chapter_package(chapter_id)?;
    state
        .store
        .lock()
        .expect("store lock")
        .save_chapter_package(&pkg)?;
    let arc = Arc::new(pkg);
    state.set_active_package(Arc::clone(&arc));
    Ok(arc)
}

fn handle_get_page(state: Arc<SharedState>, sender: AppLoadSender, req: GetPageRequest) {
    let gen = state.chapter_gen.load(Ordering::Relaxed);
    let Some(pkg) = state.get_or_load_package(req.chapter_id) else {
        send_error(&sender, "page_missing", "Chapter package not loaded");
        return;
    };
    if req.page_index >= pkg.pages.len() {
        return;
    }

    // If a background prefetch worker is already downloading this exact page, wait briefly so we reuse it cleanly.
    for _ in 0..80 {
        let is_inflight = state
            .in_flight_pages
            .lock()
            .expect("inflight pages")
            .contains(&(req.chapter_id, req.page_index));
        if !is_inflight {
            break;
        }
        thread::sleep(std::time::Duration::from_millis(75));
    }

    match ensure_page_ready(&state, &pkg, req.page_index) {
        Ok((slices, cached_count)) => {
            let payload = build_bounded_page_payload(&pkg, req.page_index, slices, cached_count);
            let _ = sender.send_json(MSG_OUT_PAGE_READY, &payload);
            spawn_prefetch_pages(state, sender, pkg, req.page_index, gen);
        }
        Err(err) => {
            send_error(
                &sender,
                "page_download_failed",
                format!("Page {} failed: {err}", req.page_index + 1),
            );
        }
    }
}

fn handle_download_full_chapter(
    state: Arc<SharedState>,
    sender: AppLoadSender,
    req: DownloadFullChapterRequest,
) {
    let Some(pkg) = state.get_or_load_package(req.chapter_id) else {
        send_error(&sender, "not_loaded", "Open the chapter first to cache it.");
        return;
    };
    let total = pkg.pages.len();
    let pending_indices: Vec<usize> = (0..total)
        .filter(|&idx| {
            state
                .store
                .lock()
                .expect("store lock")
                .load_prepared_page(req.chapter_id, idx)
                .ok()
                .flatten()
                .is_none()
        })
        .collect();

    if pending_indices.is_empty() {
        let _ = sender.send_json(
            MSG_OUT_DOWNLOAD_PROGRESS,
            &DownloadProgressPayload {
                chapter_id: req.chapter_id,
                done: total,
                total,
                stage: "Offline Ready".to_string(),
            },
        );
        return;
    }

    let queue = Arc::new(Mutex::new(pending_indices));
    let mut handles = Vec::new();
    for _ in 0..4 {
        let st = Arc::clone(&state);
        let tx = sender.clone();
        let pkg_clone = Arc::clone(&pkg);
        let q = Arc::clone(&queue);
        handles.push(thread::spawn(move || loop {
            let next = { q.lock().expect("dl queue").pop() };
            let Some(page_idx) = next else {
                break;
            };
            if let Ok((_slices, cached_count)) = ensure_page_ready(&st, &pkg_clone, page_idx) {
                let _ = tx.send_json(
                    MSG_OUT_DOWNLOAD_PROGRESS,
                    &DownloadProgressPayload {
                        chapter_id: req.chapter_id,
                        done: cached_count,
                        total,
                        stage: format!("Caching offline {cached_count}/{total}"),
                    },
                );
            }
        }));
    }

    for h in handles {
        let _ = h.join();
    }
    let state_payload = state.build_state_payload();
    let _ = sender.send_json(MSG_OUT_STATE, &state_payload);
}

fn handle_save_vocabulary(
    state: &SharedState,
    sender: &AppLoadSender,
    req: SaveVocabularyRequest,
) {
    let proficiency = req.proficiency.clamp(0, 4);

    {
        let store = state.store.lock().expect("store lock");
        let _ = store.update_local_vocab(
            req.chapter_id,
            req.entry_id,
            req.lemma_entry_id,
            &req.surface,
            proficiency,
            req.vocabulary_id,
        );
    }
    // Reload active package in memory next time so future pages see updated proficiency.
    *state.active_package.lock().expect("pkg lock") = None;

    let cfg = state.snapshot_config();
    let sync_result = LexiriseClient::from_config(&cfg)
        .and_then(|client| client.save_vocabulary(&req));

    let (vocabulary_id, queued, pending_sync_count) = match sync_result {
        Ok(saved_id) => {
            let final_id = saved_id.or(req.vocabulary_id);
            let store = state.store.lock().expect("store lock");
            if final_id.is_some() {
                let _ = store.update_local_vocab(
                    req.chapter_id,
                    req.entry_id,
                    req.lemma_entry_id,
                    &req.surface,
                    proficiency,
                    final_id,
                );
            }
            (final_id, false, store.pending_count())
        }
        Err(_) => {
            let store = state.store.lock().expect("store lock");
            let count = store
                .enqueue(QueuedMutation::Vocab(req.clone()))
                .unwrap_or_else(|_| store.pending_count());
            (req.vocabulary_id, true, count)
        }
    };

    // If the user saved updated notes for this word, reflect it in the in-memory lookup cache.
    if req.notes.is_some() {
        let key_surface = format!("{}:{}", req.language.trim(), req.surface.trim());
        let mut cache = state.word_details_cache.lock().expect("word cache lock");
        if let Some(entry) = cache.get_mut(&key_surface) {
            entry.notes = req.notes.clone();
        }
        if let Some(lemma) = req.lemma.as_deref().map(str::trim).filter(|s| !s.is_empty()) {
            let key_lemma = format!("{}:{}", req.language.trim(), lemma);
            if let Some(entry) = cache.get_mut(&key_lemma) {
                entry.notes = req.notes.clone();
            }
        }
    }

    let _ = sender.send_json(
        MSG_OUT_VOCAB_UPDATED,
        &VocabUpdatedPayload {
            chapter_id: req.chapter_id,
            entry_id: req.entry_id,
            lemma_entry_id: req.lemma_entry_id,
            surface: req.surface,
            proficiency,
            vocabulary_id,
            queued,
            pending_sync_count,
        },
    );
}

fn handle_explain_context(
    state: &SharedState,
    sender: &AppLoadSender,
    req: ExplainContextRequest,
) {
    let cfg = state.snapshot_config();
    let res = LexiriseClient::from_config(&cfg).and_then(|client| {
        client.explain_context(
            &req.language,
            &req.text,
            req.char_start,
            req.char_end,
            req.question.as_deref(),
        )
    });

    match res {
        Ok(answer) => {
            let _ = sender.send_json(
                MSG_OUT_CONTEXT_EXPLANATION,
                &ContextExplanationPayload {
                    ok: true,
                    answer: Some(answer),
                    error: None,
                },
            );
        }
        Err(err) => {
            let _ = sender.send_json(
                MSG_OUT_CONTEXT_EXPLANATION,
                &ContextExplanationPayload {
                    ok: false,
                    answer: None,
                    error: Some(err.to_string()),
                },
            );
        }
    }
}

fn handle_lookup_online(state: &SharedState, sender: &AppLoadSender, req: LookupOnlineRequest) {
    let cache_key = format!("{}:{}", req.language.trim(), req.text.trim());
    if let Some(cached) = state
        .word_details_cache
        .lock()
        .expect("word cache lock")
        .get(&cache_key)
        .cloned()
    {
        let _ = sender.send_json(
            MSG_OUT_ONLINE_LOOKUP,
            &OnlineLookupPayload {
                ok: true,
                surface: req.text,
                details: Some(cached),
                error: None,
            },
        );
        return;
    }

    let cfg = state.snapshot_config();
    let res = LexiriseClient::from_config(&cfg)
        .and_then(|client| client.lookup_dictionary_rich(&req.language, &req.text, req.vocabulary_id));

    match res {
        Ok(mut details) => {
            // Keep payload strictly below AppLoad's 56 KB message limit.
            let mut payload = OnlineLookupPayload {
                ok: true,
                surface: req.text.clone(),
                details: Some(details.clone()),
                error: None,
            };
            let target_bytes = MAX_SAFE_OUTBOUND_BYTES.saturating_sub(4096);
            if serde_json::to_vec(&payload).map(|v| v.len()).unwrap_or(0) > target_bytes {
                details.supplemental.clear();
                details.examples.truncate(3);
                if let Some(ci) = details.character_info.as_mut() {
                    ci.top_words.truncate(4);
                }
                payload.details = Some(details.clone());
            }
            {
                let mut cache = state.word_details_cache.lock().expect("word cache lock");
                if cache.len() >= 150 {
                    cache.clear();
                }
                cache.insert(cache_key, details);
            }
            let _ = sender.send_json(MSG_OUT_ONLINE_LOOKUP, &payload);
        }
        Err(err) => {
            let _ = sender.send_json(
                MSG_OUT_ONLINE_LOOKUP,
                &OnlineLookupPayload {
                    ok: false,
                    surface: req.text,
                    details: None,
                    error: Some(err.to_string()),
                },
            );
        }
    }
}

fn handle_update_progress(
    state: &SharedState,
    sender: &AppLoadSender,
    req: UpdateProgressRequest,
) {
    {
        let store = state.store.lock().expect("store lock");
        let _ = store.update_local_progress(req.chapter_id, req.page_index.max(0) as usize);
    }

    let cfg = state.snapshot_config();
    let sync_result =
        LexiriseClient::from_config(&cfg).and_then(|client| client.save_progress(&req));

    if sync_result.is_err() {
        let store = state.store.lock().expect("store lock");
        let pending = store
            .enqueue(QueuedMutation::Progress(req))
            .unwrap_or_else(|_| store.pending_count());
        let _ = sender.send_json(
            MSG_OUT_SYNC_STATUS,
            &SyncStatusPayload {
                pending_count: pending,
                synced_count: 0,
                last_error: None,
            },
        );
    }
}

// === SRS Study, Character Practice & Word Practice handlers ===

fn handle_fetch_study_summary(
    state: &SharedState,
    sender: &AppLoadSender,
    req: FetchStudySummaryRequest,
) {
    let cfg = state.snapshot_config();
    let client = match LexiriseClient::from_config(&cfg) {
        Ok(c) => c,
        Err(err) => {
            send_error(sender, "study_summary_failed", err.to_string());
            return;
        }
    };

    let mut languages = cfg.user_languages.clone();
    if languages.is_empty() {
        if let Ok(fetched) = client.fetch_user_languages() {
            if !fetched.is_empty() {
                languages = fetched.clone();
                let mut guard = state.config.lock().expect("config lock");
                guard.user_languages = fetched;
                normalize_config(&mut guard);
                let _ = save_config(&state.data_dir, &guard);
            }
        }
    }

    let selected: Option<String> = req
        .language
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(|s| s.to_string())
        .or_else(|| {
            if !cfg.active_language.trim().is_empty() {
                Some(cfg.active_language.clone())
            } else {
                languages.first().cloned()
            }
        });

    if let Some(ref lang) = selected {
        let mut guard = state.config.lock().expect("config lock");
        if guard.active_language != *lang {
            guard.active_language = lang.clone();
            let _ = save_config(&state.data_dir, &guard);
        }
    }

    match client.fetch_study_summary(selected.as_deref(), languages) {
        Ok(mut summary) => {
            summary.saved_sessions.truncate(20);
            summary.decks.truncate(20);
            let _ = sender.send_json(MSG_OUT_STUDY_SUMMARY, &summary);
        }
        Err(err) => send_error(sender, "study_summary_failed", err.to_string()),
    }
}

fn handle_start_study_session(
    state: &SharedState,
    sender: &AppLoadSender,
    req: StartStudySessionRequest,
) {
    let cfg = state.snapshot_config();
    let client = match LexiriseClient::from_config(&cfg) {
        Ok(c) => c,
        Err(err) => {
            send_error(sender, "study_session_failed", err.to_string());
            return;
        }
    };

    match client.start_study_session(&req) {
        Ok(mut session) => {
            // Keep study session payload safely under AppLoad's MAX_MESSAGE_LENGTH while preserving rich card backs.
            let safe_budget = MAX_SAFE_OUTBOUND_BYTES - 4_096;
            if serde_json::to_string(&session)
                .map(|s| s.len())
                .unwrap_or(0)
                > safe_budget
            {
                for card in &mut session.cards {
                    card.examples.truncate(1);
                    card.definitions.truncate(3);
                }
            }
            while session.cards.len() > 5
                && serde_json::to_string(&session)
                    .map(|s| s.len())
                    .unwrap_or(0)
                    > safe_budget
            {
                let next_len = (session.cards.len() * 3) / 4;
                session.cards.truncate(next_len.max(5));
            }
            let _ = sender.send_json(MSG_OUT_STUDY_SESSION, &session);
        }
        Err(err) => send_error(sender, "study_session_failed", err.to_string()),
    }
}

fn handle_submit_study_review(
    state: &SharedState,
    sender: &AppLoadSender,
    req: SubmitStudyReviewRequest,
) {
    let queued_review = QueuedStudyReview {
        session_id: req.session_id,
        review_id: req.review_id.clone(),
        vocabulary_id: req.vocabulary_id,
        direction: req.direction,
        rating: req.rating,
        reviewed_at: now_rfc3339_utc(),
        duration_ms: req.duration_ms,
    };

    let cfg = state.snapshot_config();
    let res = LexiriseClient::from_config(&cfg)
        .and_then(|client| client.submit_study_review(&queued_review));

    match res {
        Ok(next_due_at) => {
            let pending = state.store.lock().expect("store lock").pending_count();
            let _ = sender.send_json(
                MSG_OUT_REVIEW_ACK,
                &ReviewAckPayload {
                    review_id: req.review_id,
                    vocabulary_id: req.vocabulary_id,
                    queued_offline: false,
                    pending_sync_count: pending,
                    next_due_at,
                },
            );
        }
        Err(_) => {
            let store = state.store.lock().expect("store lock");
            let pending = store
                .enqueue(QueuedMutation::StudyReview(queued_review))
                .unwrap_or_else(|_| store.pending_count());
            let _ = sender.send_json(
                MSG_OUT_REVIEW_ACK,
                &ReviewAckPayload {
                    review_id: req.review_id,
                    vocabulary_id: req.vocabulary_id,
                    queued_offline: true,
                    pending_sync_count: pending,
                    next_due_at: None,
                },
            );
        }
    }
}

fn handle_fetch_character_practice(
    state: &SharedState,
    sender: &AppLoadSender,
    req: FetchCharacterPracticeRequest,
) {
    let cfg = state.snapshot_config();
    let client = match LexiriseClient::from_config(&cfg) {
        Ok(c) => c,
        Err(err) => {
            send_error(sender, "character_practice_failed", err.to_string());
            return;
        }
    };

    let source = req
        .source
        .as_deref()
        .filter(|s| matches!(*s, "due" | "learning" | "recent" | "all"))
        .unwrap_or("due");
    let limit = req.limit.unwrap_or(24).clamp(1, 60);

    match client.fetch_character_practice(&req.language, source, limit) {
        Ok(mut payload) => {
            let safe_budget = MAX_SAFE_OUTBOUND_BYTES - 4_096;
            while payload.characters.len() > 5
                && serde_json::to_string(&payload)
                    .map(|s| s.len())
                    .unwrap_or(0)
                    > safe_budget
            {
                let next_len = (payload.characters.len() * 3) / 4;
                payload.characters.truncate(next_len.max(5));
            }
            let _ = sender.send_json(MSG_OUT_CHARACTER_PRACTICE, &payload);
        }
        Err(err) => send_error(sender, "character_practice_failed", err.to_string()),
    }
}

fn handle_update_vocab_proficiency(
    state: &SharedState,
    sender: &AppLoadSender,
    req: UpdateVocabProficiencyRequest,
) {
    let proficiency = req.proficiency.clamp(0, 4);
    let cfg = state.snapshot_config();
    let res = LexiriseClient::from_config(&cfg).and_then(|client| {
        client.update_vocabulary_proficiency(req.vocabulary_id, proficiency, None)
    });

    match res {
        Ok(()) => {
            let pending = state.store.lock().expect("store lock").pending_count();
            let _ = sender.send_json(
                MSG_OUT_VOCAB_PROFICIENCY_ACK,
                &VocabProficiencyAckPayload {
                    vocabulary_id: req.vocabulary_id,
                    proficiency,
                    queued_offline: false,
                    pending_sync_count: pending,
                },
            );
        }
        Err(_) => {
            let store = state.store.lock().expect("store lock");
            let pending = store
                .enqueue(QueuedMutation::VocabProficiency(
                    UpdateVocabProficiencyRequest {
                        vocabulary_id: req.vocabulary_id,
                        proficiency,
                    },
                ))
                .unwrap_or_else(|_| store.pending_count());
            let _ = sender.send_json(
                MSG_OUT_VOCAB_PROFICIENCY_ACK,
                &VocabProficiencyAckPayload {
                    vocabulary_id: req.vocabulary_id,
                    proficiency,
                    queued_offline: true,
                    pending_sync_count: pending,
                },
            );
        }
    }
}

fn flush_queue(state: &SharedState, sender: &AppLoadSender, report_when_empty: bool) {
    let items = state.store.lock().expect("store lock").load_queue();
    if items.is_empty() {
        if report_when_empty {
            let _ = sender.send_json(
                MSG_OUT_SYNC_STATUS,
                &SyncStatusPayload {
                    pending_count: 0,
                    synced_count: 0,
                    last_error: None,
                },
            );
        }
        return;
    }

    let cfg = state.snapshot_config();
    let client = match LexiriseClient::from_config(&cfg) {
        Ok(c) => c,
        Err(err) => {
            let _ = sender.send_json(
                MSG_OUT_SYNC_STATUS,
                &SyncStatusPayload {
                    pending_count: items.len(),
                    synced_count: 0,
                    last_error: Some(err.to_string()),
                },
            );
            return;
        }
    };

    let mut remaining = Vec::new();
    let mut synced = 0usize;
    let mut last_error = None;

    for item in items {
        let res = match &item {
            QueuedMutation::Vocab(v) => client.save_vocabulary(v).map(|saved_id| {
                if let Some(id) = saved_id {
                    let store = state.store.lock().expect("store lock");
                    let _ = store.update_local_vocab(
                        v.chapter_id,
                        v.entry_id,
                        v.lemma_entry_id,
                        &v.surface,
                        v.proficiency,
                        Some(id),
                    );
                }
            }),
            QueuedMutation::Progress(p) => client.save_progress(p),
            QueuedMutation::StudyReview(r) => client.submit_study_review(r).map(|_| ()),
            QueuedMutation::VocabProficiency(vp) => {
                client.update_vocabulary_proficiency(vp.vocabulary_id, vp.proficiency, None)
            }
        };
        match res {
            Ok(()) => synced += 1,
            Err(err) => {
                last_error = Some(err.to_string());
                remaining.push(item);
            }
        }
    }

    let pending_count = remaining.len();
    let _ = state.store.lock().expect("store lock").save_queue(&remaining);
    let _ = sender.send_json(
        MSG_OUT_SYNC_STATUS,
        &SyncStatusPayload {
            pending_count,
            synced_count: synced,
            last_error,
        },
    );
}
