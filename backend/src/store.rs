use crate::protocol::{
    CachedChapterMeta, CachedChapterSummary, ComicDictionaryEntry, ComicSeriesSummary,
    QueuedStudyReview, RawApiComicPackage, ReaderSlice, SaveVocabularyRequest,
    UpdateProgressRequest, UpdateVocabProficiencyRequest,
};
use anyhow::{Context, Result};
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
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
        fs::create_dir_all(root.join("thumbs"))?;
        Ok(Self { root })
    }

    pub fn chapter_dir(&self, chapter_id: i64) -> PathBuf {
        self.root.join("chapters").join(chapter_id.to_string())
    }

    pub fn chapter_pages_dir(&self, chapter_id: i64) -> PathBuf {
        self.chapter_dir(chapter_id).join("pages")
    }

    fn chapter_package_path(&self, chapter_id: i64) -> PathBuf {
        self.chapter_dir(chapter_id).join("package.json")
    }

    fn chapter_meta_path(&self, chapter_id: i64) -> PathBuf {
        self.chapter_dir(chapter_id).join("meta.json")
    }

    fn chapter_page_path(&self, chapter_id: i64, page_index: usize) -> PathBuf {
        self.chapter_dir(chapter_id)
            .join(format!("page_{page_index}.json"))
    }

    pub fn thumbnail_path(&self, series_id: i64) -> PathBuf {
        self.root.join("thumbs").join(format!("{series_id}.jpg"))
    }

    pub fn thumbnail_file_url(&self, series_id: i64) -> Option<String> {
        let p = self.thumbnail_path(series_id);
        if p.exists() {
            Some(format!("file://{}", p.to_string_lossy()))
        } else {
            None
        }
    }

    pub fn save_thumbnail(&self, series_id: i64, bytes: &[u8]) -> Result<String> {
        let dir = self.root.join("thumbs");
        fs::create_dir_all(&dir)?;
        let path = self.thumbnail_path(series_id);
        let tmp = dir.join(format!("{series_id}.jpg.tmp"));
        fs::write(&tmp, bytes)?;
        fs::rename(&tmp, &path)?;
        Ok(format!("file://{}", path.to_string_lossy()))
    }

    pub fn save_chapter_package(&self, pkg: &RawApiComicPackage) -> Result<CachedChapterMeta> {
        let dir = self.chapter_dir(pkg.chapter.id);
        fs::create_dir_all(&dir)?;
        let path = self.chapter_package_path(pkg.chapter.id);
        let tmp = dir.join("package.json.tmp");
        fs::write(&tmp, serde_json::to_string(pkg)?)?;
        fs::rename(&tmp, &path)?;

        let existing_meta = self.load_chapter_meta(pkg.chapter.id);
        let title = pkg
            .chapter
            .title
            .clone()
            .or_else(|| pkg.chapter.title_en.clone())
            .unwrap_or_else(|| format!("Chapter {}", pkg.chapter.id));
        let total_pages = pkg.pages.len();
        let resume_page_index = existing_meta
            .as_ref()
            .map(|m| m.resume_page_index)
            .unwrap_or_else(|| pkg.chapter.progress.unwrap_or(0).max(0) as usize)
            .min(total_pages.saturating_sub(1));
        let cached_pages = existing_meta
            .map(|m| m.cached_pages)
            .unwrap_or_default();

        let meta = CachedChapterMeta {
            chapter_id: pkg.chapter.id,
            series_id: pkg.chapter.series_id,
            title,
            language: pkg.chapter.language.clone(),
            total_pages,
            cached_pages,
            resume_page_index,
            cached_at_epoch_s: now_epoch_s(),
        };
        self.save_chapter_meta(&meta)?;
        Ok(meta)
    }

    pub fn load_chapter_package(&self, chapter_id: i64) -> Result<Option<RawApiComicPackage>> {
        let path = self.chapter_package_path(chapter_id);
        if !path.exists() {
            return Ok(None);
        }
        let raw = fs::read_to_string(&path)
            .with_context(|| format!("failed to read chapter package {}", path.display()))?;
        let pkg: RawApiComicPackage = serde_json::from_str(&raw)?;
        Ok(Some(pkg))
    }

    pub fn load_chapter_meta(&self, chapter_id: i64) -> Option<CachedChapterMeta> {
        let path = self.chapter_meta_path(chapter_id);
        fs::read_to_string(path)
            .ok()
            .and_then(|raw| serde_json::from_str(&raw).ok())
    }

    pub fn save_chapter_meta(&self, meta: &CachedChapterMeta) -> Result<()> {
        let dir = self.chapter_dir(meta.chapter_id);
        fs::create_dir_all(&dir)?;
        let path = self.chapter_meta_path(meta.chapter_id);
        let tmp = dir.join("meta.json.tmp");
        fs::write(&tmp, serde_json::to_string(meta)?)?;
        fs::rename(&tmp, &path)?;
        Ok(())
    }

    pub fn load_prepared_page(
        &self,
        chapter_id: i64,
        page_index: usize,
    ) -> Result<Option<Vec<ReaderSlice>>> {
        let path = self.chapter_page_path(chapter_id, page_index);
        if !path.exists() {
            return Ok(None);
        }
        let raw = fs::read_to_string(&path)?;
        let slices: Vec<ReaderSlice> = serde_json::from_str(&raw)?;
        // Verify slice JPEG files still exist on disk.
        for s in &slices {
            if let Some(p) = s.image_file_url.strip_prefix("file://") {
                if !Path::new(p).exists() {
                    return Ok(None);
                }
            }
        }
        Ok(Some(slices))
    }

    pub fn save_prepared_page(
        &self,
        chapter_id: i64,
        page_index: usize,
        slices: &[ReaderSlice],
    ) -> Result<usize> {
        let dir = self.chapter_dir(chapter_id);
        fs::create_dir_all(&dir)?;
        let path = self.chapter_page_path(chapter_id, page_index);
        let tmp = dir.join(format!("page_{page_index}.json.tmp"));
        fs::write(&tmp, serde_json::to_string(slices)?)?;
        fs::rename(&tmp, &path)?;

        let cached_count = if let Some(mut meta) = self.load_chapter_meta(chapter_id) {
            if !meta.cached_pages.contains(&page_index) {
                meta.cached_pages.push(page_index);
                meta.cached_pages.sort_unstable();
            }
            meta.cached_at_epoch_s = now_epoch_s();
            let count = meta.cached_pages.len();
            let _ = self.save_chapter_meta(&meta);
            count
        } else {
            1
        };
        Ok(cached_count)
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
            let meta_path = entry.path().join("meta.json");
            if let Ok(raw) = fs::read_to_string(&meta_path) {
                if let Ok(meta) = serde_json::from_str::<CachedChapterMeta>(&raw) {
                    list.push(CachedChapterSummary {
                        chapter_id: meta.chapter_id,
                        series_id: meta.series_id,
                        title: meta.title,
                        language: meta.language,
                        slice_count: meta.total_pages,
                        resume_slice_index: meta.resume_page_index,
                        cached_at_epoch_s: meta.cached_at_epoch_s,
                    });
                    continue;
                }
            }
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

    pub fn update_local_progress(&self, chapter_id: i64, page_index: usize) -> Result<()> {
        if let Some(mut meta) = self.load_chapter_meta(chapter_id) {
            meta.resume_page_index = page_index.min(meta.total_pages.saturating_sub(1));
            self.save_chapter_meta(&meta)?;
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
        let target_ids: Vec<i64> = [entry_id, lemma_entry_id].into_iter().flatten().collect();

        // 1. Update package.json entries & raw bubble tokens so future page slices inherit it.
        if let Ok(Some(mut pkg)) = self.load_chapter_package(chapter_id) {
            for id in &target_ids {
                if let Some(entry) = pkg.entries.get_mut(&id.to_string()) {
                    entry.proficiency = proficiency;
                    if vocabulary_id.is_some() {
                        entry.vocabulary_id = vocabulary_id;
                    }
                }
            }
            for page in &mut pkg.pages {
                for bubble in &mut page.bubbles {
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
            let dir = self.chapter_dir(chapter_id);
            let tmp = dir.join("package.json.tmp");
            let _ = fs::write(&tmp, serde_json::to_string(&pkg)?);
            let _ = fs::rename(&tmp, self.chapter_package_path(chapter_id));
        }

        // 2. Update cached page_*.json slices.
        if let Some(meta) = self.load_chapter_meta(chapter_id) {
            for page_idx in meta.cached_pages {
                if let Ok(Some(mut slices)) = self.load_prepared_page(chapter_id, page_idx) {
                    let mut dirty = false;
                    for slice in &mut slices {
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
                                let matched_surface =
                                    target_ids.is_empty() && token.surface == surface;
                                if matched_id || matched_surface {
                                    token.proficiency = proficiency;
                                    if vocabulary_id.is_some() {
                                        token.vocabulary_id = vocabulary_id;
                                    }
                                    dirty = true;
                                }
                            }
                        }
                    }
                    if dirty {
                        let _ = self.save_prepared_page(chapter_id, page_idx, &slices);
                    }
                }
            }
        }
        Ok(())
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
        if let QueuedMutation::Progress(ref next_p) = item {
            queue.retain(|existing| {
                !matches!(existing, QueuedMutation::Progress(p) if p.chapter_id == next_p.chapter_id)
            });
        }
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

/// Extracts only the dictionary entries referenced by tokens on a single page's
/// slices, keeping each outbound IPC message small (< 48 KB).
pub fn extract_entries_for_slices(
    slices: &[ReaderSlice],
    all_entries: &HashMap<String, ComicDictionaryEntry>,
) -> HashMap<String, ComicDictionaryEntry> {
    let mut out = HashMap::new();
    for slice in slices {
        for bubble in &slice.bubbles {
            for token in &bubble.tokens {
                if let Some(eid) = token.entry_id {
                    let key = eid.to_string();
                    if let Some(entry) = all_entries.get(&key) {
                        out.entry(key).or_insert_with(|| entry.clone());
                    }
                }
                if let Some(lid) = token.lemma_entry_id {
                    let key = lid.to_string();
                    if let Some(entry) = all_entries.get(&key) {
                        out.entry(key).or_insert_with(|| entry.clone());
                    }
                }
            }
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::protocol::{
        ComicChapterMeta, ComicToken, RawApiComicBubble, RawApiComicPage, ComicBubbleBox,
        ComicRect, ReaderBubble,
    };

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
    fn persists_per_page_slices_updates_vocab_and_coalesces_queues() {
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
        entries.insert(
            "99".to_string(),
            ComicDictionaryEntry {
                id: 99,
                word: "魔法".to_string(),
                lang: "ja".to_string(),
                reading: Some("まほう".to_string()),
                definitions: vec!["magic".to_string()],
                part_of_speech: vec!["noun".to_string()],
                rank: Some(600),
                proficiency: 0,
                vocabulary_id: None,
                examples: vec![],
            },
        );

        let img_path = tmp.join("p0.jpg");
        fs::write(&img_path, b"jpg").unwrap();

        let pkg = RawApiComicPackage {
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
            pages: vec![RawApiComicPage {
                id: 100,
                page_index: 0,
                width: Some(1000),
                height: Some(1400),
                image_path: "/v1/comics/chapters/7/pages/100/image".to_string(),
                bubbles: vec![RawApiComicBubble {
                    segment_id: 10,
                    segment_index: Some(0),
                    text: "冒険だ".to_string(),
                    translation: Some("It's an adventure".to_string()),
                    writing_mode: Some("vertical-rl".to_string()),
                    box_rect: ComicBubbleBox {
                        x: Some(0.1),
                        y: Some(0.2),
                        w: Some(0.3),
                        h: Some(0.2),
                        px: ComicRect {
                            x: 100.0,
                            y: 280.0,
                            w: 300.0,
                            h: 280.0,
                        },
                    },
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
            entries: entries.clone(),
        };

        store.save_chapter_package(&pkg).unwrap();
        let slices = vec![ReaderSlice {
            slice_index: 0,
            source_page_id: 100,
            source_page_index: 0,
            image_file_url: format!("file://{}", img_path.to_string_lossy()),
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
                tokens: pkg.pages[0].bubbles[0].tokens.clone(),
            }],
        }];
        store.save_prepared_page(7, 0, &slices).unwrap();

        let scoped_entries = extract_entries_for_slices(&slices, &entries);
        assert_eq!(scoped_entries.len(), 1);
        assert!(scoped_entries.contains_key("42"));
        assert!(!scoped_entries.contains_key("99"));

        store
            .update_local_vocab(7, Some(42), None, "冒険", 3, Some(999))
            .unwrap();

        let reloaded = store.load_prepared_page(7, 0).unwrap().unwrap();
        assert_eq!(reloaded[0].bubbles[0].tokens[0].proficiency, 3);
        assert_eq!(reloaded[0].bubbles[0].tokens[0].vocabulary_id, Some(999));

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

        let _ = fs::remove_dir_all(&tmp);
    }
}
