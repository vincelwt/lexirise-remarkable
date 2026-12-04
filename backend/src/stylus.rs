use crate::appload::AppLoadSender;
#[cfg(target_os = "linux")]
use crate::protocol::{StylusToolPayload, MSG_OUT_STYLUS_TOOL};

/// Passively listens (read-only, never grabbing the device) to the reMarkable
/// marker evdev node so flipping the Marker Plus to the tail eraser (scrubber)
/// switches the writing pad to stroke-eraser mode in < 1 ms and forwards
/// normalized eraser coordinates even when xochitl suppresses Qt UI events for
/// BTN_TOOL_RUBBER.
#[cfg(target_os = "linux")]
pub fn spawn_marker_watcher(sender: AppLoadSender) {
    use std::fs::{self, File};
    use std::io::Read;
    use std::os::unix::io::AsRawFd;
    use std::path::PathBuf;
    use std::thread;
    use std::time::{Duration, Instant};

    const EV_SYN: u16 = 0;
    const EV_KEY: u16 = 1;
    const EV_ABS: u16 = 3;

    const SYN_REPORT: u16 = 0;
    const BTN_TOOL_PEN: u16 = 320;
    const BTN_TOOL_RUBBER: u16 = 321;
    const BTN_TOUCH: u16 = 330;

    const ABS_X: u16 = 0;
    const ABS_Y: u16 = 1;

    // _IOR('E', 0x40 + axis, struct input_absinfo) where sizeof(input_absinfo) == 24
    const EVIOCGABS_X: u32 = 0x8018_4540;
    const EVIOCGABS_Y: u32 = 0x8018_4541;

    #[repr(C)]
    #[derive(Clone, Copy)]
    struct InputEvent {
        tv_sec: libc::c_long,
        tv_usec: libc::c_long,
        type_: u16,
        code: u16,
        value: i32,
    }

    #[repr(C)]
    #[derive(Clone, Copy, Default)]
    struct InputAbsInfo {
        value: i32,
        minimum: i32,
        maximum: i32,
        fuzz: i32,
        flat: i32,
        resolution: i32,
    }

    fn query_abs_bounds(fd: i32, req: u32) -> Option<(i32, i32)> {
        let mut info = InputAbsInfo::default();
        let rc = unsafe { libc::ioctl(fd, req as _, &mut info as *mut InputAbsInfo) };
        if rc == 0 && info.maximum > info.minimum {
            Some((info.minimum, info.maximum))
        } else {
            None
        }
    }

    fn find_marker_event_device() -> Option<PathBuf> {
        let entries = fs::read_dir("/sys/class/input").ok()?;
        let mut fallback: Option<PathBuf> = None;
        for entry in entries.flatten() {
            let fname = entry.file_name().to_string_lossy().to_string();
            if !fname.starts_with("event") {
                continue;
            }
            let name_path = entry.path().join("device/name");
            let Ok(name) = fs::read_to_string(name_path) else {
                continue;
            };
            let lower = name.trim().to_lowercase();
            let dev_path = PathBuf::from("/dev/input").join(&fname);
            if lower.contains("marker") || lower.contains("wacom") || lower.contains("stylus") {
                return Some(dev_path);
            }
            if lower.contains("pen") {
                fallback = Some(dev_path);
            }
        }
        fallback
    }

    thread::spawn(move || {
        let Some(dev_path) = find_marker_event_device() else {
            return;
        };
        let Ok(mut file) = File::open(&dev_path) else {
            return;
        };

        let fd = file.as_raw_fd();
        let (min_x, max_x) = query_abs_bounds(fd, EVIOCGABS_X).unwrap_or((0, 11180));
        let (min_y, max_y) = query_abs_bounds(fd, EVIOCGABS_Y).unwrap_or((0, 15340));
        let span_x = (max_x - min_x).max(1) as f64;
        let span_y = (max_y - min_y).max(1) as f64;
        // rM2 Wacom digitizer is landscape-oriented (20967x15725); Paper Pro Elan is portrait (11180x15340)
        let rotated_wacom = max_x > max_y;

        let ev_size = std::mem::size_of::<InputEvent>();
        let mut buf = vec![0u8; ev_size];
        let mut last_tool = "";
        let mut rubber_active = false;
        let mut touching = false;
        let mut cur_x = min_x;
        let mut cur_y = min_y;
        let mut last_erase_emit = Instant::now() - Duration::from_secs(1);
        let mut last_nx = -1.0_f64;
        let mut last_ny = -1.0_f64;

        while file.read_exact(&mut buf).is_ok() {
            let ev: InputEvent =
                unsafe { std::ptr::read_unaligned(buf.as_ptr() as *const InputEvent) };

            match ev.type_ {
                EV_KEY => match ev.code {
                    BTN_TOOL_RUBBER => {
                        rubber_active = ev.value != 0;
                        let next_tool = if rubber_active { "eraser" } else { "pen" };
                        if next_tool != last_tool {
                            last_tool = next_tool;
                            let _ = sender.send_json(
                                MSG_OUT_STYLUS_TOOL,
                                &StylusToolPayload {
                                    tool: next_tool.to_string(),
                                    touching: false,
                                    nx: None,
                                    ny: None,
                                },
                            );
                        }
                    }
                    BTN_TOOL_PEN => {
                        if ev.value != 0 {
                            rubber_active = false;
                            if last_tool != "pen" {
                                last_tool = "pen";
                                let _ = sender.send_json(
                                    MSG_OUT_STYLUS_TOOL,
                                    &StylusToolPayload {
                                        tool: "pen".to_string(),
                                        touching: false,
                                        nx: None,
                                        ny: None,
                                    },
                                );
                            }
                        }
                    }
                    BTN_TOUCH => {
                        touching = ev.value != 0;
                        if !touching {
                            last_nx = -1.0;
                            last_ny = -1.0;
                        }
                    }
                    _ => {}
                },
                EV_ABS => match ev.code {
                    ABS_X => cur_x = ev.value,
                    ABS_Y => cur_y = ev.value,
                    _ => {}
                },
                EV_SYN if ev.code == SYN_REPORT => {
                    if rubber_active && touching {
                        let (nx, ny) = if rotated_wacom {
                            let x = ((cur_y - min_y) as f64 / span_y).clamp(0.0, 1.0);
                            let y = (1.0 - ((cur_x - min_x) as f64 / span_x)).clamp(0.0, 1.0);
                            (x, y)
                        } else {
                            let x = ((cur_x - min_x) as f64 / span_x).clamp(0.0, 1.0);
                            let y = ((cur_y - min_y) as f64 / span_y).clamp(0.0, 1.0);
                            (x, y)
                        };
                        let moved = (nx - last_nx).abs() > 0.004 || (ny - last_ny).abs() > 0.004;
                        if moved && last_erase_emit.elapsed() >= Duration::from_millis(20) {
                            last_erase_emit = Instant::now();
                            last_nx = nx;
                            last_ny = ny;
                            let _ = sender.send_json(
                                MSG_OUT_STYLUS_TOOL,
                                &StylusToolPayload {
                                    tool: "eraser".to_string(),
                                    touching: true,
                                    nx: Some(nx),
                                    ny: Some(ny),
                                },
                            );
                        }
                    }
                }
                _ => {}
            }
        }
    });
}

#[cfg(not(target_os = "linux"))]
pub fn spawn_marker_watcher(_sender: AppLoadSender) {}
