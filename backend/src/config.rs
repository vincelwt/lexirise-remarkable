use crate::protocol::{AppConfig, PublicConfigView, SaveConfigRequest};
use anyhow::{Context, Result};
use std::env;
use std::fs;
use std::path::{Path, PathBuf};

/// Official Lexirise production API base URL.
/// Optional local override via `LEXIRISE_API_URL` environment variable for development.
pub const LEXIRISE_API_URL: &str = "https://api.lexirise.app";

pub fn resolve_api_url() -> String {
    if let Ok(override_url) = env::var("LEXIRISE_API_URL") {
        let trimmed = override_url.trim().trim_end_matches('/');
        if !trimmed.is_empty() {
            return trimmed.to_string();
        }
    }
    LEXIRISE_API_URL.to_string()
}

#[derive(Debug, Clone, Copy)]
pub struct ScreenProfile {
    pub max_width: u32,
    pub aspect_ratio: f64,
}

pub fn screen_profile(profile: &str) -> ScreenProfile {
    match profile {
        "move" => ScreenProfile {
            max_width: 954,
            aspect_ratio: 1696.0 / 954.0,
        },
        "rm2" => ScreenProfile {
            max_width: 1404,
            aspect_ratio: 1872.0 / 1404.0,
        },
        _ => ScreenProfile {
            max_width: 1620,
            aspect_ratio: 2160.0 / 1620.0,
        },
    }
}

pub fn detect_device_model() -> String {
    if let Ok(machine) = fs::read_to_string("/sys/devices/soc0/machine") {
        let trimmed = machine.trim();
        if !trimmed.is_empty() {
            return trimmed.to_string();
        }
    }
    if let Ok(hostname) = fs::read_to_string("/proc/sys/kernel/hostname") {
        let trimmed = hostname.trim();
        if !trimmed.is_empty() {
            return trimmed.to_string();
        }
    }
    "reMarkable Paper Pro".to_string()
}

pub fn detect_device_profile() -> String {
    let lower = detect_device_model().to_lowercase();
    if lower.contains("chiappa") || lower.contains("move") {
        return "move".to_string();
    }
    if lower.contains("ferrari") || lower.contains("paper pro") {
        return "rmpp".to_string();
    }
    if lower.contains("zero-sugar") || lower.contains("rm2") || lower.contains("2") {
        return "rm2".to_string();
    }
    "rmpp".to_string()
}

pub fn resolve_data_dir() -> PathBuf {
    if let Ok(explicit) = env::var("LEXIRISE_RM_DATA_DIR") {
        let trimmed = explicit.trim();
        if !trimmed.is_empty() {
            return PathBuf::from(trimmed);
        }
    }
    if Path::new("/home/root").exists() {
        return PathBuf::from("/home/root/.local/share/lexirise-remarkable");
    }
    if let Ok(home) = env::var("HOME") {
        return PathBuf::from(home).join(".local/share/lexirise-remarkable");
    }
    PathBuf::from("./lexirise-remarkable-data")
}

pub fn default_config() -> AppConfig {
    let profile = detect_device_profile();
    let grayscale = profile == "rm2";
    let device_id = format!("remarkable-{profile}");
    AppConfig {
        api_key: String::new(),
        user_name: String::new(),
        user_languages: Vec::new(),
        active_language: String::new(),
        device_profile: profile,
        reading_direction: "rtl".to_string(),
        show_bubble_outlines: true,
        grayscale,
        device_id,
    }
}

pub fn load_or_init_config(data_dir: &Path) -> Result<AppConfig> {
    fs::create_dir_all(data_dir)
        .with_context(|| format!("failed to create data dir {}", data_dir.display()))?;
    let primary = data_dir.join("config.json");
    if primary.exists() {
        let raw = fs::read_to_string(&primary)?;
        if let Ok(mut cfg) = serde_json::from_str::<AppConfig>(&raw) {
            normalize_config(&mut cfg);
            return Ok(cfg);
        }
    }

    // Seed from app directory config.json if deployed alongside manifest.json.
    if let Ok(cwd) = env::current_dir() {
        let seed = cwd.join("config.json");
        if seed.exists() {
            if let Ok(raw) = fs::read_to_string(&seed) {
                if let Ok(mut cfg) = serde_json::from_str::<AppConfig>(&raw) {
                    normalize_config(&mut cfg);
                    save_config(data_dir, &cfg)?;
                    return Ok(cfg);
                }
            }
        }
    }

    let cfg = default_config();
    save_config(data_dir, &cfg)?;
    Ok(cfg)
}

pub fn save_config(data_dir: &Path, config: &AppConfig) -> Result<()> {
    fs::create_dir_all(data_dir)?;
    let path = data_dir.join("config.json");
    let tmp = data_dir.join("config.json.tmp");
    let serialized = serde_json::to_string_pretty(config)?;
    fs::write(&tmp, serialized)?;
    fs::rename(&tmp, &path)?;
    Ok(())
}

pub fn apply_config_patch(current: &mut AppConfig, patch: SaveConfigRequest) {
    if let Some(lang) = patch.active_language {
        let cleaned = lang.trim().to_string();
        if !cleaned.is_empty() {
            current.active_language = cleaned;
        }
    }
    if let Some(profile) = patch.device_profile {
        if matches!(profile.as_str(), "rmpp" | "move" | "rm2") {
            current.device_profile = profile;
        }
    }
    if let Some(dir) = patch.reading_direction {
        if matches!(dir.as_str(), "rtl" | "ltr") {
            current.reading_direction = dir;
        }
    }
    if let Some(show) = patch.show_bubble_outlines {
        current.show_bubble_outlines = show;
    }
    if let Some(gray) = patch.grayscale {
        current.grayscale = gray;
    }
    normalize_config(current);
}

pub fn disconnect_account(current: &mut AppConfig) {
    current.api_key.clear();
    current.user_name.clear();
    current.user_languages.clear();
    current.active_language.clear();
}

pub fn normalize_config(cfg: &mut AppConfig) {
    cfg.api_key = cfg.api_key.trim().to_string();
    cfg.user_name = cfg.user_name.trim().to_string();
    cfg.user_languages.retain(|l| !l.trim().is_empty());
    if cfg.active_language.trim().is_empty() {
        if let Some(first) = cfg.user_languages.first() {
            cfg.active_language = first.clone();
        }
    }
    if !matches!(cfg.device_profile.as_str(), "rmpp" | "move" | "rm2") {
        cfg.device_profile = "rmpp".to_string();
    }
    if !matches!(cfg.reading_direction.as_str(), "rtl" | "ltr") {
        cfg.reading_direction = "rtl".to_string();
    }
    if cfg.device_id.trim().is_empty() {
        cfg.device_id = format!("remarkable-{}", cfg.device_profile);
    }
}

pub fn to_public_view(cfg: &AppConfig) -> PublicConfigView {
    let preview = if cfg.api_key.is_empty() {
        String::new()
    } else if cfg.api_key.len() <= 8 {
        "••••••••".to_string()
    } else {
        let prefix = &cfg.api_key[..4];
        let suffix = &cfg.api_key[cfg.api_key.len() - 4..];
        format!("{prefix}••••{suffix}")
    };

    PublicConfigView {
        has_api_key: !cfg.api_key.is_empty(),
        api_key_preview: preview,
        user_name: cfg.user_name.clone(),
        user_languages: cfg.user_languages.clone(),
        active_language: cfg.active_language.clone(),
        device_profile: cfg.device_profile.clone(),
        reading_direction: cfg.reading_direction.clone(),
        show_bubble_outlines: cfg.show_bubble_outlines,
        grayscale: cfg.grayscale,
        device_id: cfg.device_id.clone(),
    }
}
