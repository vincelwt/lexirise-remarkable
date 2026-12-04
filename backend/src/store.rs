use crate::protocol::{
    CachedChapterSummary, ChapterReaderBundle, ComicSeriesSummary, QueuedStudyReview,
    SaveVocabularyRequest, UpdateProgressRequest, UpdateVocabProficiencyRequest,
};
use anyhow::{Context, Result};
use serde::{Deserialize, Serialize};
use std::fs;
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "camelCase")]
pub enum QueuedMutation {
    Vocab(SaveVocabularyRequest),
    Progress(UpdateProgressRequest),
    StudyReview(QueuedStudyReview),
    VocabProficiency(UpdateVocabProficiencyRequest),
}

pub fn now_epoch_s() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0)
}

/// Formats a UTC Unix timestamp (seconds) as ISO-8601 / RFC3339 without extra crates.
pub fn epoch_secs_to_rfc3339_utc(secs: u64) -> String {
    let days = (secs / 86_400) as i64;
    let rem = secs % 86_400;
    let hour = rem / 3_600;
    let minute = (rem % 3_600) / 60;
    let second = rem % 60;

    // Howard Hinnant's civil_from_days algorithm (exact proleptic Gregorian calendar).
    let z = days + 719_468;
    let era = if z >= 0 { z } else { z - 146_096 } / 146_097;
    let doe = (z - era * 146_097) as u64;
    let yoe = (doe - doe / 1_460 + doe / 36_524 - doe / 146_096) / 365;
    let y = (yoe as i64) + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    let year = y + if m <= 2 { 1 } else { 0 };

    format!("{year:04}-{m:02}-{d:02}T{hour:02}:{minute:02}:{second:02}Z")
}

pub fn now_rfc3339_utc() -> String {
    epoch_secs_to_rfc3339_utc(now_epoch_s())
}

pub struct LocalStore {
    root: PathBuf,
}

impl LocalStore {
    pub fn new(root: PathBuf) -> Result<Self> {
        fs::create_dir_all(root.join("chapters"))?;
        Ok(Self { root })
    }

    pub fn chapter_dir(&self, chapter_id: i64) -> PathBuf {
        self.root.join("chapters").join(chapter_id.to_string())
    }

    pub fn chapter_pages_dir(&self, chapter_id: i64) -> PathBuf {
        self.chapter_dir(chapter_id).join("pages")
    }

    pub fn chapter_manifest_path(&self, chapter_id: i64) -> PathBuf {
        self.chapter_dir(chapter_id).join("reader.json")
    }

    pub fn load_chapter(&self, chapter_id: i64) -> Result<Option<ChapterReaderBundle>> {
        let path = self.chapter_manifest_path(chapter_id);
        if !path.exists() {
            return Ok(None);
        }
        let raw = fs::read_to_string(&path)
            .with_context(|| format!("failed to read cached chapter {}", path.display()))?;
        let bundle: ChapterReaderBundle = serde_json::from_str(&raw)?;
        Ok(Some(bundle))
    }

    pub fn save_chapter(&self, bundle: &ChapterReaderBundle) -> Result<()> {
        let dir = self.chapter_dir(bundle.chapter.id);
        fs::create_dir_all(&dir)?;
        let path = self.chapter_manifest_path(bundle.chapter.id);
        let tmp = dir.join("reader.json.tmp");
        fs::write(&tmp, serde_json::to_string(bundle)?)?;
        fs::rename(&tmp, &path)?;
        Ok(())
    }

    pub fn delete_chapter(&self, chapter_id: i64) -> Result<()> {
        let dir = self.chapter_dir(chapter_id);
        if dir.exists() {
            fs::remove_dir_all(&dir)?;
        }
        Ok(())
    }

    pub fn list_cached_chapters(&self) -> Vec<CachedChapterSummary> {
        let chapters_dir = self.root.join("chapters");
        let Ok(entries) = fs::read_dir(&chapters_dir) else {
            return Vec::new();
        };

        let mut list = Vec::new();
        for entry in entries.flatten() {
            let manifest_path = entry.path().join("reader.json");
            let Ok(raw) = fs::read_to_string(&manifest_path) else {
                continue;
            };
            let Ok(bundle) = serde_json::from_str::<ChapterReaderBundle>(&raw) else {
                continue;
            };
            let title = bundle
                .chapter
                .title
                .clone()
                .or_else(|| bundle.chapter.title_en.clone())
                .unwrap_or_else(|| format!("Chapter {}", bundle.chapter.id));
            list.push(CachedChapterSummary {
                chapter_id: bundle.chapter.id,
                series_id: bundle.chapter.series_id,
                title,
                language: bundle.chapter.language.clone(),
                slice_count: bundle.slices.len(),
                resume_slice_index: bundle.resume_slice_index,
                cached_at_epoch_s: bundle.cached_at_epoch_s,
            });
        }
        list.sort_by(|a, b| b.cached_at_epoch_s.cmp(&a.cached_at_epoch_s));
        list
    }

    pub fn cached_chapter_ids(&self) -> Vec<i64> {
        self.list_cached_chapters()
            .into_iter()
            .map(|c| c.chapter_id)
            .collect()
    }

    pub fn save_library_cache(&self, items: &[ComicSeriesSummary]) -> Result<()> {
        let path = self.root.join("library_cache.json");
        let tmp = self.root.join("library_cache.json.tmp");
        fs::write(&tmp, serde_json::to_string(items)?)?;
        fs::rename(&tmp, &path)?;
        Ok(())
    }

    pub fn load_library_cache(&self) -> Vec<ComicSeriesSummary> {
        let path = self.root.join("library_cache.json");
        fs::read_to_string(path)
            .ok()
            .and_then(|raw| serde_json::from_str(&raw).ok())
            .unwrap_or_default()
    }

    pub fn update_local_progress(&self, chapter_id: i64, slice_index: usize) -> Result<()> {
        if let Some(mut bundle) = self.load_chapter(chapter_id)? {
            let max_idx = bundle.slices.len().saturating_sub(1);
            bundle.resume_slice_index = slice_index.min(max_idx);
            self.save_chapter(&bundle)?;
        }
        Ok(())
    }

    pub fn update_local_vocab(
        &self,
        chapter_id: i64,
        entry_id: Option<i64>,
        lemma_entry_id: Option<i64>,
        surface: &str,
        proficiency: i32,
        vocabulary_id: Option<i64>,
    ) -> Result<()> {
        let Some(mut bundle) = self.load_chapter(chapter_id)? else {
            return Ok(());
        };

        let target_ids: Vec<i64> = [entry_id, lemma_entry_id]
            .into_iter()
            .flatten()
            .collect();

        for slice in &mut bundle.slices {
            for bubble in &mut slice.bubbles {
                for token in &mut bubble.tokens {
                    let matched_id = token
                        .entry_id
                        .map(|id| target_ids.contains(&id))
                        .unwrap_or(false)
                        || token
                            .lemma_entry_id
                            .map(|id| target_ids.contains(&id))
                            .unwrap_or(false);
                    let matched_surface = target_ids.is_empty() && token.surface == surface;
                    if matched_id || matched_surface {
                        token.proficiency = proficiency;
                        if vocabulary_id.is_some() {
                            token.vocabulary_id = vocabulary_id;
                        }
                    }
                }
            }
        }

        for id in &target_ids {
            if let Some(entry) = bundle.entries.get_mut(&id.to_string()) {
                entry.proficiency = proficiency;
                if vocabulary_id.is_some() {
                    entry.vocabulary_id = vocabulary_id;
                }
            }
        }

        self.save_chapter(&bundle)
    }

    fn queue_path(&self) -> PathBuf {
        self.root.join("sync_queue.json")
    }

    pub fn load_queue(&self) -> Vec<QueuedMutation> {
        fs::read_to_string(self.queue_path())
            .ok()
            .and_then(|raw| serde_json::from_str(&raw).ok())
            .unwrap_or_default()
    }

    pub fn save_queue(&self, queue: &[QueuedMutation]) -> Result<()> {
        let path = self.queue_path();
        let tmp = self.root.join("sync_queue.json.tmp");
        fs::write(&tmp, serde_json::to_string(queue)?)?;
        fs::rename(&tmp, &path)?;
        Ok(())
    }

    pub fn enqueue(&self, item: QueuedMutation) -> Result<usize> {
        let mut queue = self.load_queue();
        // Coalesce repeated progress mutations for the same chapter.
        if let QueuedMutation::Progress(ref next_p) = item {
            queue.retain(|existing| {
                !matches!(existing, QueuedMutation::Progress(p) if p.chapter_id == next_p.chapter_id)
            });
        }
        // Coalesce repeated proficiency updates for the same vocabulary item.
        if let QueuedMutation::VocabProficiency(ref next_vp) = item {
            queue.retain(|existing| {
                !matches!(existing, QueuedMutation::VocabProficiency(vp) if vp.vocabulary_id == next_vp.vocabulary_id)
            });
        }
        queue.push(item);
        let len = queue.len();
        self.save_queue(&queue)?;
        Ok(len)
    }

    pub fn pending_count(&self) -> usize {
        self.load_queue().len()
    }

    #[allow(dead_code)]
    pub fn root(&self) -> &Path {
        &self.root
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::protocol::{
        ComicChapterMeta, ComicDictionaryEntry, ComicToken, ReaderBubble, ReaderSlice,
    };
    use std::collections::HashMap;

    #[test]
    fn formats_rfc3339_utc_timestamps_accurately() {
        assert_eq!(epoch_secs_to_rfc3339_utc(0), "1970-01-01T00:00:00Z");
        assert_eq!(
            epoch_secs_to_rfc3339_utc(1_700_000_000),
            "2023-11-14T22:13:20Z"
        );
        assert_eq!(
            epoch_secs_to_rfc3339_utc(1_709_164_800),
            "2024-02-29T00:00:00Z"
        );
    }

    #[test]
    fn updates_local_chapter_vocab_and_coalesces_queues() {
        let tmp = std::env::temp_dir().join(format!(
            "lexirise-rm-store-test-{}",
            now_epoch_s() ^ std::process::id() as u64
        ));
        let store = LocalStore::new(tmp.clone()).unwrap();

        let mut entries = HashMap::new();
        entries.insert(
            "42".to_string(),
            ComicDictionaryEntry {
                id: 42,
                word: "冒険".to_string(),
                lang: "ja".to_string(),
                reading: Some("ぼうけん".to_string()),
                definitions: vec!["adventure".to_string()],
                part_of_speech: vec!["noun".to_string()],
                rank: Some(500),
                proficiency: 0,
                vocabulary_id: None,
                examples: vec![],
            },
        );

        let bundle = ChapterReaderBundle {
            chapter: ComicChapterMeta {
                id: 7,
                series_id: Some(1),
                title: Some("Ch 1".to_string()),
                title_en: None,
                episode_no: Some(1),
                language: "ja".to_string(),
                translation_target: "en".to_string(),
                progress: Some(0),
                total_pages: 1,
                full_token_status: "complete".to_string(),
            },
            slices: vec![ReaderSlice {
                slice_index: 0,
                source_page_id: 100,
                source_page_index: 0,
                image_file_url: "file:///tmp/p0.jpg".to_string(),
                width: 1000,
                height: 1400,
                bubbles: vec![ReaderBubble {
                    segment_id: 10,
                    text: "冒険だ".to_string(),
                    translation: Some("It's an adventure".to_string()),
                    writing_mode: Some("vertical-rl".to_string()),
                    x: 0.1,
                    y: 0.2,
                    w: 0.3,
                    h: 0.2,
                    tokens: vec![ComicToken {
                        surface: "冒険".to_string(),
                        lemma: Some("冒険".to_string()),
                        entry_id: Some(42),
                        lemma_entry_id: None,
                        reading: Some("ぼうけん".to_string()),
                        contextual_gloss: Some("adventure".to_string()),
                        is_word_like: true,
                        char_start: Some(0),
                        char_end: Some(2),
                        proficiency: 0,
                        vocabulary_id: None,
                    }],
                }],
            }],
            entries,
            resume_slice_index: 0,
            cached_at_epoch_s: 123,
        };

        store.save_chapter(&bundle).unwrap();
        store
            .update_local_vocab(7, Some(42), None, "冒険", 3, Some(999))
            .unwrap();

        let reloaded = store.load_chapter(7).unwrap().unwrap();
        assert_eq!(reloaded.slices[0].bubbles[0].tokens[0].proficiency, 3);
        assert_eq!(
            reloaded.slices[0].bubbles[0].tokens[0].vocabulary_id,
            Some(999)
        );
        assert_eq!(reloaded.entries["42"].proficiency, 3);

        store
            .enqueue(QueuedMutation::Progress(UpdateProgressRequest {
                chapter_id: 7,
                page_index: 1,
                slice_index: 1,
                total_pages: 10,
                completed: None,
                active_seconds: Some(10),
            }))
            .unwrap();
        let len = store
            .enqueue(QueuedMutation::Progress(UpdateProgressRequest {
                chapter_id: 7,
                page_index: 4,
                slice_index: 4,
                total_pages: 10,
                completed: None,
                active_seconds: Some(20),
            }))
            .unwrap();
        assert_eq!(len, 1);

        let len = store
            .enqueue(QueuedMutation::StudyReview(QueuedStudyReview {
                session_id: "sess-1".to_string(),
                review_id: "rev-1".to_string(),
                vocabulary_id: 999,
                direction: "forward".to_string(),
                rating: "good".to_string(),
                reviewed_at: "2026-12-04T15:00:00Z".to_string(),
                duration_ms: Some(3200),
            }))
            .unwrap();
        assert_eq!(len, 2);

        let _ = fs::remove_dir_all(&tmp);
    }
}
