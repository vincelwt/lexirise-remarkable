use crate::protocol::{RawApiComicBubble, RawApiComicPage, ReaderBubble, ReaderSlice};
use anyhow::{Context, Result};
use image::ImageFormat;
use std::fs;
use std::path::Path;

#[derive(Debug, Clone)]
struct PixelBubble {
    source_index: usize,
    x0: f64,
    y0: f64,
    x1: f64,
    y1: f64,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct VerticalSlice {
    pub y0: u32,
    pub y1: u32,
}

fn resolve_pixel_bubbles(
    page: &RawApiComicPage,
    img_w: u32,
    img_h: u32,
) -> Vec<PixelBubble> {
    let fw = img_w as f64;
    let fh = img_h as f64;
    let mut resolved = Vec::with_capacity(page.bubbles.len());

    for (idx, bubble) in page.bubbles.iter().enumerate() {
        let bx = &bubble.box_rect;
        let (x0, y0, x1, y1) = match (bx.x, bx.y, bx.w, bx.h) {
            (Some(nx), Some(ny), Some(nw), Some(nh)) => (
                (nx * fw).clamp(0.0, fw),
                (ny * fh).clamp(0.0, fh),
                ((nx + nw) * fw).clamp(0.0, fw),
                ((ny + nh) * fh).clamp(0.0, fh),
            ),
            _ => {
                let scale_x = page
                    .width
                    .filter(|&w| w > 4)
                    .map(|w| fw / w as f64)
                    .unwrap_or(1.0);
                let scale_y = page
                    .height
                    .filter(|&h| h > 4)
                    .map(|h| fh / h as f64)
                    .unwrap_or(1.0);
                let px0 = (bx.px.x * scale_x).clamp(0.0, fw);
                let py0 = (bx.px.y * scale_y).clamp(0.0, fh);
                let px1 = ((bx.px.x + bx.px.w) * scale_x).clamp(px0, fw);
                let py1 = ((bx.px.y + bx.px.h) * scale_y).clamp(py0, fh);
                (px0, py0, px1, py1)
            }
        };

        if x1 > x0 && y1 > y0 {
            resolved.push(PixelBubble {
                source_index: idx,
                x0,
                y0,
                x1,
                y1,
            });
        }
    }

    resolved
}

/// Computes non-overlapping (or bubble-preserving) vertical slices for tall comic/webtoon strips.
/// Standard manga pages stay as a single slice; tall strips are sliced near `target_aspect`
/// while avoiding cuts through speech bubbles whenever geometrically possible.
pub fn plan_vertical_slices(
    img_w: u32,
    img_h: u32,
    bubble_ranges: &[(f64, f64)],
    target_aspect: f64,
) -> Vec<VerticalSlice> {
    if img_w == 0 || img_h == 0 {
        return Vec::new();
    }

    let current_aspect = img_h as f64 / img_w as f64;
    if current_aspect <= target_aspect * 1.35 {
        return vec![VerticalSlice { y0: 0, y1: img_h }];
    }

    let target_h = ((img_w as f64 * target_aspect).round() as u32).max(200);
    let min_h = (target_h / 3).max(80);
    let max_h = ((target_h as f64 * 1.28).round() as u32).max(target_h + 40);
    let margin: u32 = 12;

    let mut slices = Vec::new();
    let mut cursor: u32 = 0;

    while cursor < img_h {
        let remaining = img_h - cursor;
        if remaining <= max_h {
            slices.push(VerticalSlice {
                y0: cursor,
                y1: img_h,
            });
            break;
        }

        let mut end = (cursor + target_h).min(img_h);

        // Adjust cut boundary so we don't slice through a speech bubble.
        for _ in 0..4 {
            let mut adjusted = false;
            for &(by0, by1) in bubble_ranges {
                let b_top = by0.floor().max(0.0) as u32;
                let b_bot = by1.ceil().min(img_h as f64) as u32;
                if b_top < end && b_bot > end {
                    let above = b_top.saturating_sub(margin);
                    let below = (b_bot + margin).min(img_h);
                    if above >= cursor + min_h {
                        end = above;
                        adjusted = true;
                        break;
                    } else if below <= cursor + max_h && below > end {
                        end = below;
                        adjusted = true;
                        break;
                    }
                }
            }
            if !adjusted {
                break;
            }
        }

        if end <= cursor {
            end = (cursor + target_h).min(img_h);
        }

        // Avoid leaving a tiny sliver as the final page.
        if img_h - end < (target_h / 5).max(40) {
            end = img_h;
        }

        slices.push(VerticalSlice { y0: cursor, y1: end });
        cursor = end;
    }

    slices
}

fn project_bubbles_for_slice(
    raw_bubbles: &[RawApiComicBubble],
    pixel_bubbles: &[PixelBubble],
    img_w: u32,
    slice: VerticalSlice,
) -> Vec<ReaderBubble> {
    let fw = img_w as f64;
    let sy0 = slice.y0 as f64;
    let sy1 = slice.y1 as f64;
    let sh = (slice.y1 - slice.y0) as f64;
    if fw <= 0.0 || sh <= 0.0 {
        return Vec::new();
    }

    let mut out = Vec::new();
    for pb in pixel_bubbles {
        let inter_y0 = pb.y0.max(sy0);
        let inter_y1 = pb.y1.min(sy1);
        let bubble_h = (pb.y1 - pb.y0).max(1.0);
        let overlap = inter_y1 - inter_y0;
        // Include bubble if at least 25% of it is visible in this slice.
        if overlap <= 0.0 || (overlap / bubble_h) < 0.25 {
            continue;
        }

        let src = &raw_bubbles[pb.source_index];
        out.push(ReaderBubble {
            segment_id: src.segment_id,
            text: src.text.clone(),
            translation: src.translation.clone(),
            writing_mode: src.writing_mode.clone(),
            x: round4((pb.x0 / fw).clamp(0.0, 1.0)),
            y: round4(((inter_y0 - sy0) / sh).clamp(0.0, 1.0)),
            w: round4(((pb.x1 - pb.x0) / fw).clamp(0.0, 1.0)),
            h: round4(((inter_y1 - inter_y0) / sh).clamp(0.0, 1.0)),
            tokens: src.tokens.clone(),
        });
    }

    out
}

fn round4(v: f64) -> f64 {
    (v * 10_000.0).round() / 10_000.0
}

pub fn prepare_page_slices(
    page: &RawApiComicPage,
    raw_image_bytes: &[u8],
    pages_dir: &Path,
    starting_slice_index: usize,
    target_aspect: f64,
) -> Result<Vec<ReaderSlice>> {
    fs::create_dir_all(pages_dir)?;

    let decoded = image::load_from_memory(raw_image_bytes)
        .with_context(|| format!("failed to decode comic page {}", page.id))?;
    let img_w = decoded.width();
    let img_h = decoded.height();

    let pixel_bubbles = resolve_pixel_bubbles(page, img_w, img_h);
    let ranges: Vec<(f64, f64)> = pixel_bubbles.iter().map(|b| (b.y0, b.y1)).collect();
    let plan = plan_vertical_slices(img_w, img_h, &ranges, target_aspect);

    // Single slice: write raw JPEG directly without re-encoding when already JPEG.
    if plan.len() == 1 && plan[0].y0 == 0 && plan[0].y1 == img_h {
        let filename = format!("p{}_s0.jpg", page.id);
        let file_path = pages_dir.join(&filename);
        let is_jpeg = raw_image_bytes.len() >= 3
            && raw_image_bytes[0] == 0xFF
            && raw_image_bytes[1] == 0xD8
            && raw_image_bytes[2] == 0xFF;
        if is_jpeg {
            fs::write(&file_path, raw_image_bytes)?;
        } else {
            decoded.save_with_format(&file_path, ImageFormat::Jpeg)?;
        }

        let bubbles = project_bubbles_for_slice(&page.bubbles, &pixel_bubbles, img_w, plan[0]);
        let abs = fs::canonicalize(&file_path).unwrap_or(file_path);
        return Ok(vec![ReaderSlice {
            slice_index: starting_slice_index,
            source_page_id: page.id,
            source_page_index: page.page_index,
            image_file_url: format!("file://{}", abs.display()),
            width: img_w,
            height: img_h,
            bubbles,
        }]);
    }

    let mut slices = Vec::with_capacity(plan.len());
    for (local_idx, slice) in plan.iter().enumerate() {
        let slice_h = slice.y1 - slice.y0;
        let cropped = decoded.crop_imm(0, slice.y0, img_w, slice_h);
        let filename = format!("p{}_s{}.jpg", page.id, local_idx);
        let file_path = pages_dir.join(&filename);
        cropped.save_with_format(&file_path, ImageFormat::Jpeg)?;

        let bubbles = project_bubbles_for_slice(&page.bubbles, &pixel_bubbles, img_w, *slice);
        let abs = fs::canonicalize(&file_path).unwrap_or(file_path);
        slices.push(ReaderSlice {
            slice_index: starting_slice_index + local_idx,
            source_page_id: page.id,
            source_page_index: page.page_index,
            image_file_url: format!("file://{}", abs.display()),
            width: img_w,
            height: slice_h,
            bubbles,
        });
    }

    Ok(slices)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn keeps_standard_manga_page_as_single_slice() {
        let slices = plan_vertical_slices(1200, 1750, &[(100.0, 300.0)], 2160.0 / 1620.0);
        assert_eq!(slices, vec![VerticalSlice { y0: 0, y1: 1750 }]);
    }

    #[test]
    fn slices_tall_webtoon_strip_without_cutting_speech_bubble() {
        // 1000x3600 strip on 4:3 Paper Pro (target_h = 1333).
        // Bubble sits across y=1260..1420 right on the naive cut at 1333.
        let bubbles = vec![(1260.0, 1420.0), (2550.0, 2720.0)];
        let slices = plan_vertical_slices(1000, 3600, &bubbles, 2160.0 / 1620.0);
        assert!(slices.len() >= 3);

        // No cut boundary may fall strictly inside either bubble.
        for slice in &slices {
            for &(by0, by1) in &bubbles {
                assert!(
                    !(slice.y1 as f64 > by0 && (slice.y1 as f64) < by1),
                    "cut at {} split bubble {}..{}",
                    slice.y1,
                    by0,
                    by1
                );
            }
        }
        assert_eq!(slices.first().unwrap().y0, 0);
        assert_eq!(slices.last().unwrap().y1, 3600);
    }
}
