use anyhow::{bail, Context, Result};
use libc::{c_void, sockaddr_un, socket, AF_UNIX};
use std::io;
use std::mem;
use std::os::unix::io::RawFd;
use std::sync::{Arc, Mutex};

pub const MAX_PACKAGE_SIZE: usize = 10 * 1024 * 1024;
/// AppLoad enforces a strict MAX_MESSAGE_LENGTH and terminates the connection on
/// violation. Keeping every outbound message well under 56 KB guarantees zero disconnects.
pub const MAX_SAFE_OUTBOUND_BYTES: usize = 56 * 1024;
pub const MSG_SYSTEM_TERMINATE: i32 = -1;
pub const MSG_SYSTEM_NEW_COORDINATOR: i32 = -2;
pub const MSG_SYSTEM_LOST_COORDINATOR: i32 = -3;

#[repr(C)]
#[derive(Debug, Clone, Copy)]
struct PacketHeader {
    msg_type: i32,
    length: i32,
}

#[derive(Debug, Clone)]
pub struct AppLoadMessage {
    pub msg_type: i32,
    pub contents: String,
}

#[derive(Clone)]
pub struct AppLoadSender {
    fd: RawFd,
    write_lock: Arc<Mutex<bool>>,
}

impl AppLoadSender {
    pub fn send(&self, msg_type: i32, contents: &str) -> Result<()> {
        let locked = self
            .write_lock
            .lock()
            .map_err(|_| anyhow::anyhow!("sender lock poisoned"))?;
        if *locked {
            bail!("AppLoad connection is closed");
        }
        send_raw(self.fd, msg_type, contents)
    }

    pub fn send_json<T: serde::Serialize>(&self, msg_type: i32, value: &T) -> Result<()> {
        let payload = serde_json::to_string(value)?;
        self.send(msg_type, &payload)
    }

    pub fn mark_closed(&self) {
        if let Ok(mut locked) = self.write_lock.lock() {
            *locked = true;
        }
    }
}

pub struct AppLoadConnection {
    fd: RawFd,
    sender: AppLoadSender,
}

#[cfg(target_os = "linux")]
const SOCKET_TYPE: libc::c_int = libc::SOCK_SEQPACKET;

#[cfg(not(target_os = "linux"))]
const SOCKET_TYPE: libc::c_int = libc::SOCK_DGRAM;

impl AppLoadConnection {
    pub fn connect(socket_path: &str) -> Result<Self> {
        let fd = unsafe { socket(AF_UNIX, SOCKET_TYPE, 0) };
        if fd == -1 {
            return Err(io::Error::last_os_error()).context("failed to create AF_UNIX socket");
        }

        let mut addr: sockaddr_un = unsafe { mem::zeroed() };
        addr.sun_family = AF_UNIX as _;
        let path_bytes = socket_path.as_bytes();
        if path_bytes.len() >= addr.sun_path.len() {
            unsafe { libc::close(fd) };
            bail!("Unix socket path too long: {socket_path}");
        }

        for (dst, &src) in addr.sun_path.iter_mut().zip(path_bytes.iter()) {
            *dst = src as _;
        }

        let connect_res = unsafe {
            libc::connect(
                fd,
                &addr as *const sockaddr_un as *const libc::sockaddr,
                mem::size_of::<sockaddr_un>() as libc::socklen_t,
            )
        };
        if connect_res != 0 {
            let err = io::Error::last_os_error();
            unsafe { libc::close(fd) };
            return Err(err).with_context(|| format!("failed to connect to {socket_path}"));
        }

        Ok(Self::from_raw_fd(fd))
    }

    pub fn from_raw_fd(fd: RawFd) -> Self {
        Self {
            fd,
            sender: AppLoadSender {
                fd,
                write_lock: Arc::new(Mutex::new(false)),
            },
        }
    }

    pub fn sender(&self) -> AppLoadSender {
        self.sender.clone()
    }

    pub fn recv(&self, scratch: &mut Vec<u8>) -> Result<Option<AppLoadMessage>> {
        let mut header = PacketHeader {
            msg_type: 0,
            length: 0,
        };

        let header_read = unsafe {
            libc::recv(
                self.fd,
                &mut header as *mut PacketHeader as *mut c_void,
                mem::size_of::<PacketHeader>(),
                0,
            )
        };

        if header_read <= 0 {
            return Ok(None);
        }
        if header_read as usize != mem::size_of::<PacketHeader>() {
            bail!("short AppLoad packet header: {header_read} bytes");
        }
        if header.length < 0 || header.length as usize > MAX_PACKAGE_SIZE {
            bail!("invalid AppLoad payload length: {}", header.length);
        }

        let payload_len = header.length as usize;
        if payload_len == 0 {
            // AppLoad's sendMessageTo always performs a second send() with 0 bytes,
            // which delivers a 0-length datagram/seqpacket on the peer. Consume it.
            let _ = unsafe { libc::recv(self.fd, scratch.as_mut_ptr() as *mut c_void, 0, 0) };
            return Ok(Some(AppLoadMessage {
                msg_type: header.msg_type,
                contents: String::new(),
            }));
        }

        if scratch.len() < payload_len {
            scratch.resize(payload_len, 0);
        }

        let body_read = unsafe {
            libc::recv(
                self.fd,
                scratch.as_mut_ptr() as *mut c_void,
                payload_len,
                0,
            )
        };
        if body_read <= 0 {
            return Ok(None);
        }

        let contents = String::from_utf8_lossy(&scratch[..body_read as usize]).into_owned();
        Ok(Some(AppLoadMessage {
            msg_type: header.msg_type,
            contents,
        }))
    }
}

impl Drop for AppLoadConnection {
    fn drop(&mut self) {
        self.sender.mark_closed();
        unsafe { libc::close(self.fd) };
    }
}

fn send_raw(fd: RawFd, msg_type: i32, contents: &str) -> Result<()> {
    let bytes = contents.as_bytes();
    if bytes.len() > MAX_SAFE_OUTBOUND_BYTES {
        eprintln!(
            "Refusing to send oversized AppLoad message type={} ({} bytes > {} limit)",
            msg_type,
            bytes.len(),
            MAX_SAFE_OUTBOUND_BYTES
        );
        bail!(
            "outbound AppLoad payload ({} bytes) exceeds safe limit ({})",
            bytes.len(),
            MAX_SAFE_OUTBOUND_BYTES
        );
    }

    let header = PacketHeader {
        msg_type,
        length: bytes.len() as i32,
    };

    let status = unsafe {
        libc::send(
            fd,
            &header as *const PacketHeader as *const c_void,
            mem::size_of::<PacketHeader>(),
            0,
        )
    };
    if status == -1 {
        return Err(io::Error::last_os_error()).context("failed to send AppLoad header");
    }

    if !bytes.is_empty() {
        let body_status = unsafe {
            libc::send(
                fd,
                bytes.as_ptr() as *const c_void,
                bytes.len(),
                0,
            )
        };
        if body_status == -1 {
            return Err(io::Error::last_os_error()).context("failed to send AppLoad payload");
        }
    }

    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn round_trips_appload_packet_header_and_utf8_payload() {
        let mut fds = [0 as libc::c_int; 2];
        let res = unsafe { libc::socketpair(AF_UNIX, SOCKET_TYPE, 0, fds.as_mut_ptr()) };
        assert_eq!(res, 0);

        let a = AppLoadConnection::from_raw_fd(fds[0]);
        let b = AppLoadConnection::from_raw_fd(fds[1]);

        a.sender()
            .send(101, r#"{"hello":"世界"}"#)
            .expect("send message");

        let mut scratch = vec![0u8; 4096];
        let msg = b
            .recv(&mut scratch)
            .expect("recv ok")
            .expect("message present");
        assert_eq!(msg.msg_type, 101);
        assert_eq!(msg.contents, r#"{"hello":"世界"}"#);
    }
}
