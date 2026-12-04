mod api;
mod appload;
mod config;
mod protocol;
mod slicer;
mod store;

use crate::api::{claim_device_link_code, LexiriseClient};
use crate::appload::{
    AppLoadConnection, AppLoadMessage, AppLoadSender, MSG_SYSTEM_LOST_COORDINATOR,
    MSG_SYSTEM_NEW_COORDINATOR, MSG_SYSTEM_TERMINATE,
};
use crate::config::{
    apply_config_patch, detect_device_model, disconnect_account, load_or_init_config,
    normalize_config, resolve_data_dir, save_config, screen_profile, to_public_view,
};
use crate::protocol::{
    AppConfig, ChapterReaderBundle, ChaptersMessagePayload, ClaimPairCodeRequest,
    ContextExplanationPayload, DeleteChapterCacheRequest, DownloadProgressPayload, ErrorPayload,
    ExplainContextRequest, FetchChaptersRequest, FetchCharacterPracticeRequest, FetchLibraryRequest,
    FetchStudySummaryRequest, LibraryMessagePayload, LookupOnlineRequest, OnlineLookupPayload,
    OpenChapterRequest, PairResultPayload, QueuedStudyReview, ReviewAckPayload, SaveConfigRequest,
    SaveVocabularyRequest, StartStudySessionRequest, StatePayload, SubmitStudyReviewRequest,
    SyncStatusPayload, UpdateProgressRequest, UpdateVocabProficiencyRequest,
    VocabProficiencyAckPayload, VocabUpdatedPayload, MSG_IN_CLAIM_PAIR_CODE,
    MSG_IN_DELETE_CHAPTER_CACHE, MSG_IN_DISCONNECT_ACCOUNT, MSG_IN_EXPLAIN_CONTEXT,
    MSG_IN_FETCH_CHAPTERS, MSG_IN_FETCH_CHARACTER_PRACTICE, MSG_IN_FETCH_LIBRARY,
    MSG_IN_FETCH_STUDY_SUMMARY, MSG_IN_FLUSH_SYNC_QUEUE, MSG_IN_GET_STATE, MSG_IN_LOOKUP_ONLINE,
    MSG_IN_OPEN_CHAPTER, MSG_IN_SAVE_CONFIG, MSG_IN_SAVE_VOCABULARY, MSG_IN_START_STUDY_SESSION,
    MSG_IN_SUBMIT_STUDY_REVIEW, MSG_IN_UPDATE_PROGRESS, MSG_IN_UPDATE_VOCAB_PROFICIENCY,
    MSG_OUT_CHAPTERS, MSG_OUT_CHAPTER_READY, MSG_OUT_CHARACTER_PRACTICE,
    MSG_OUT_CONTEXT_EXPLANATION, MSG_OUT_DOWNLOAD_PROGRESS, MSG_OUT_ERROR, MSG_OUT_LIBRARY,
    MSG_OUT_ONLINE_LOOKUP, MSG_OUT_PAIR_RESULT, MSG_OUT_REVIEW_ACK, MSG_OUT_STATE,
    MSG_OUT_STUDY_SESSION, MSG_OUT_STUDY_SUMMARY, MSG_OUT_SYNC_STATUS,
    MSG_OUT_VOCAB_PROFICIENCY_ACK, MSG_OUT_VOCAB_UPDATED,
};
use crate::slicer::prepare_page_slices;
use crate::store::{now_epoch_s, now_rfc3339_utc, LocalStore, QueuedMutation};
use anyhow::{Context, Result};
use std::env;
use std::path::PathBuf;
use std::sync::{Arc, Mutex};
use std::thread;

struct SharedState {
    data_dir: PathBuf,
    config: Mutex<AppConfig>,
    store: Mutex<LocalStore>,
}

impl SharedState {
    fn snapshot_config(&self) -> AppConfig {
        self.config.lock().expect("config lock").clone()
    }

    fn build_state_payload(&self) -> StatePayload {
        let cfg = self.snapshot_config();
        let store = self.store.lock().expect("store lock");
        StatePayload {
            config: to_public_view(&cfg),
            cached_chapters: store.list_cached_chapters(),
            pending_sync_count: store.pending_count(),
        }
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
    });

    let conn = AppLoadConnection::connect(&args[1])
        .with_context(|| format!("failed to connect to AppLoad socket {}", args[1]))?;
    let sender = conn.sender();

    let mut scratch = vec![0u8; 256 * 1024];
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
            thread::spawn(move || handle_fetch_library(&state, &sender, req));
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
                thread::spawn(move || handle_open_chapter(&state, &sender, req));
            }
            Err(err) => send_error(&sender, "bad_request", format!("Invalid request: {err}")),
        },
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

fn handle_fetch_library(state: &SharedState, sender: &AppLoadSender, req: FetchLibraryRequest) {
    let cfg = state.snapshot_config();
    let scope = req
        .scope
        .as_deref()
        .filter(|s| matches!(*s, "library" | "catalog"))
        .unwrap_or("library");

    let cached_ids = state.store.lock().expect("store lock").cached_chapter_ids();

    let client = match LexiriseClient::from_config(&cfg) {
        Ok(c) => c,
        Err(err) => {
            let cached = state.store.lock().expect("store lock").load_library_cache();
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
        Ok(res) => {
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
        }
        Err(err) => {
            let cached = state.store.lock().expect("store lock").load_library_cache();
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
        Ok(res) => {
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

fn handle_open_chapter(state: &SharedState, sender: &AppLoadSender, req: OpenChapterRequest) {
    let force_refresh = req.force_refresh.unwrap_or(false);
    if !force_refresh {
        if let Ok(Some(cached)) = state.store.lock().expect("store lock").load_chapter(req.chapter_id) {
            let _ = sender.send_json(MSG_OUT_CHAPTER_READY, &cached);
            return;
        }
    }

    let cfg = state.snapshot_config();
    let client = match LexiriseClient::from_config(&cfg) {
        Ok(c) => c,
        Err(err) => {
            send_error(sender, "not_configured", err.to_string());
            return;
        }
    };

    let _ = sender.send_json(
        MSG_OUT_DOWNLOAD_PROGRESS,
        &DownloadProgressPayload {
            chapter_id: req.chapter_id,
            done: 0,
            total: 1,
            stage: "Fetching OCR & dictionary data...".to_string(),
        },
    );

    let pkg = match client.fetch_chapter_package(req.chapter_id) {
        Ok(p) => p,
        Err(err) => {
            send_error(sender, "chapter_download_failed", err.to_string());
            return;
        }
    };

    let profile = screen_profile(&cfg.device_profile);
    let pages_dir = {
        let store = state.store.lock().expect("store lock");
        let _ = store.delete_chapter(req.chapter_id);
        store.chapter_pages_dir(req.chapter_id)
    };

    let total_pages = pkg.pages.len();
    let mut all_slices = Vec::new();
    for (idx, page) in pkg.pages.iter().enumerate() {
        let _ = sender.send_json(
            MSG_OUT_DOWNLOAD_PROGRESS,
            &DownloadProgressPayload {
                chapter_id: req.chapter_id,
                done: idx,
                total: total_pages.max(1),
                stage: format!("Downloading page {} of {}...", idx + 1, total_pages),
            },
        );

        let image_bytes = match client.download_page_image(
            &page.image_path,
            profile.max_width,
            cfg.grayscale,
        ) {
            Ok(bytes) => bytes,
            Err(err) => {
                send_error(
                    sender,
                    "page_download_failed",
                    format!("Page {} failed: {err}", idx + 1),
                );
                return;
            }
        };

        match prepare_page_slices(
            page,
            &image_bytes,
            &pages_dir,
            all_slices.len(),
            profile.aspect_ratio,
        ) {
            Ok(mut slices) => all_slices.append(&mut slices),
            Err(err) => {
                send_error(
                    sender,
                    "page_slice_failed",
                    format!("Preparing page {} failed: {err}", idx + 1),
                );
                return;
            }
        }
    }

    let resume_page = pkg.chapter.progress.unwrap_or(0).max(0);
    let resume_slice_index = all_slices
        .iter()
        .position(|s| s.source_page_index >= resume_page)
        .unwrap_or(0);

    let bundle = ChapterReaderBundle {
        chapter: pkg.chapter,
        slices: all_slices,
        entries: pkg.entries,
        resume_slice_index,
        cached_at_epoch_s: now_epoch_s(),
    };

    if let Err(err) = state.store.lock().expect("store lock").save_chapter(&bundle) {
        send_error(sender, "cache_save_failed", err.to_string());
        return;
    }

    let _ = sender.send_json(
        MSG_OUT_DOWNLOAD_PROGRESS,
        &DownloadProgressPayload {
            chapter_id: req.chapter_id,
            done: total_pages.max(1),
            total: total_pages.max(1),
            stage: "Ready".to_string(),
        },
    );

    let _ = sender.send_json(MSG_OUT_CHAPTER_READY, &bundle);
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
    let cfg = state.snapshot_config();
    let res = LexiriseClient::from_config(&cfg)
        .and_then(|client| client.lookup_dictionary(&req.language, &req.text));

    match res {
        Ok(entry) => {
            let _ = sender.send_json(
                MSG_OUT_ONLINE_LOOKUP,
                &OnlineLookupPayload {
                    ok: true,
                    surface: req.text,
                    entry: Some(entry),
                    error: None,
                },
            );
        }
        Err(err) => {
            let _ = sender.send_json(
                MSG_OUT_ONLINE_LOOKUP,
                &OnlineLookupPayload {
                    ok: false,
                    surface: req.text,
                    entry: None,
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
        let _ = store.update_local_progress(req.chapter_id, req.slice_index.max(0) as usize);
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
        Ok(summary) => {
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
        Ok(session) => {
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
        Ok(payload) => {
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
