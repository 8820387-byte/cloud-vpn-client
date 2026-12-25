use crate::service::caller::Caller;
use once_cell::sync::Lazy;
use serde::Deserialize;
use sha2::{Digest, Sha256};
use std::fs::File;
use std::io::{self, Read};
use std::net::SocketAddr;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::Mutex;
use warp::http::StatusCode;
use warp::{Filter, Reply};

const LISTEN_PORT: u16 = 47890;
const CORE_FILE: &str = "FlClashCore.exe";
const MAX_BODY: u64 = 4096;

/// `path` is still sent by the app. It is ignored: the helper only ever starts
/// the core that sits next to it.
#[derive(Debug, Deserialize, Clone)]
pub struct StartParams {
    pub arg: String,
}

static PROCESS: Lazy<Mutex<Option<Child>>> = Lazy::new(|| Mutex::new(None));

fn core_path() -> io::Result<PathBuf> {
    let helper = std::env::current_exe()?;
    let dir = helper
        .parent()
        .ok_or_else(|| io::Error::new(io::ErrorKind::NotFound, "helper directory"))?;
    Ok(dir.join(CORE_FILE))
}

/// Other processes may read the file while it is held, but not write, rename or
/// delete it, so what was hashed is what gets started.
#[cfg(windows)]
fn open_locked(path: &Path) -> io::Result<File> {
    use std::os::windows::fs::OpenOptionsExt;
    const FILE_SHARE_READ: u32 = 1;
    std::fs::OpenOptions::new()
        .read(true)
        .share_mode(FILE_SHARE_READ)
        .open(path)
}

#[cfg(not(windows))]
fn open_locked(path: &Path) -> io::Result<File> {
    File::open(path)
}

fn sha256_reader(mut reader: impl Read) -> io::Result<String> {
    let mut hasher = Sha256::new();
    let mut buffer = [0; 65536];
    loop {
        let count = reader.read(&mut buffer)?;
        if count == 0 {
            return Ok(format!("{:x}", hasher.finalize()));
        }
        hasher.update(&buffer[..count]);
    }
}

/// The app passes the loopback port its core socket listens on, nothing else.
fn parse_port(arg: &str) -> Option<u16> {
    if arg.is_empty() || !arg.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    arg.parse::<u16>().ok().filter(|port| *port != 0)
}

fn is_local_host(host: Option<&str>) -> bool {
    matches!(host, Some("127.0.0.1:47890") | Some("localhost:47890"))
}

fn start(params: StartParams, caller: Caller) -> Result<(), String> {
    let port = parse_port(&params.arg).ok_or("invalid core port")?;
    if !caller.owns_listener(port) {
        return Err("the core port does not belong to the caller".to_string());
    }
    let path = core_path().map_err(|e| e.to_string())?;
    let file = open_locked(&path).map_err(|e| e.to_string())?;
    let hash = sha256_reader(&file).map_err(|e| e.to_string())?;
    if hash != env!("TOKEN") {
        return Err("core verification failed".to_string());
    }

    let mut process = PROCESS.lock().unwrap_or_else(|e| e.into_inner());
    stop_child(&mut process);
    let child = Command::new(&path)
        .arg(port.to_string())
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|e| e.to_string())?;
    *process = Some(child);
    drop(file);
    Ok(())
}

fn stop_child(process: &mut Option<Child>) {
    if let Some(mut child) = process.take() {
        let _ = child.kill();
        let _ = child.wait();
    }
}

fn forbidden() -> warp::reply::WithStatus<String> {
    warp::reply::with_status("forbidden".to_string(), StatusCode::FORBIDDEN)
}

fn ok(body: impl Into<String>) -> warp::reply::WithStatus<String> {
    warp::reply::with_status(body.into(), StatusCode::OK)
}

/// Yields the calling process when it is a program from this installation, and
/// `None` for web pages and any other local program.
fn trusted_caller() -> impl Filter<Extract = (Option<Caller>,), Error = warp::Rejection> + Clone {
    warp::addr::remote()
        .and(warp::header::optional::<String>("host"))
        .and(warp::header::optional::<String>("origin"))
        .map(
            |remote: Option<SocketAddr>, host: Option<String>, origin: Option<String>| {
                if origin.is_some() || !is_local_host(host.as_deref()) {
                    return None;
                }
                Caller::from_peer(remote?, LISTEN_PORT)
            },
        )
}

pub async fn run_service() -> anyhow::Result<()> {
    let api_ping = warp::get()
        .and(warp::path("ping"))
        .and(warp::path::end())
        .and(trusted_caller())
        .map(|caller: Option<Caller>| match caller {
            Some(_) => ok(env!("TOKEN")),
            None => forbidden(),
        });

    let api_start = warp::post()
        .and(warp::path("start"))
        .and(warp::path::end())
        .and(trusted_caller())
        .and(warp::body::content_length_limit(MAX_BODY))
        .and(warp::body::json())
        .map(|caller: Option<Caller>, params: StartParams| match caller {
            // The app treats an empty body as success and any text as failure.
            Some(caller) => ok(start(params, caller).err().unwrap_or_default()),
            None => forbidden(),
        });

    let api_stop = warp::post()
        .and(warp::path("stop"))
        .and(warp::path::end())
        .and(trusted_caller())
        .map(|caller: Option<Caller>| match caller {
            Some(_) => {
                stop_child(&mut PROCESS.lock().unwrap_or_else(|e| e.into_inner()));
                ok("")
            }
            None => forbidden(),
        });

    warp::serve(api_ping.or(api_start).or(api_stop).map(|r| r.into_response()))
        .run(([127, 0, 0, 1], LISTEN_PORT))
        .await;

    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_plain_ports_are_accepted() {
        assert_eq!(parse_port("50123"), Some(50123));
        for bad in ["", "0", "65536", "+80", "-1", "80 ", "\\\\host\\pipe", "127.0.0.1:80"] {
            assert_eq!(parse_port(bad), None, "{bad}");
        }
    }

    #[test]
    fn rebinding_hosts_are_refused() {
        assert!(is_local_host(Some("127.0.0.1:47890")));
        assert!(is_local_host(Some("localhost:47890")));
        for bad in [None, Some("evil.test:47890"), Some("127.0.0.1"), Some("")] {
            assert!(!is_local_host(bad));
        }
    }

    #[test]
    fn hash_matches_a_known_value() {
        assert_eq!(
            sha256_reader(&b"abc"[..]).unwrap(),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        );
    }

    #[cfg(windows)]
    #[test]
    fn a_checked_core_cannot_be_swapped() {
        let path = std::env::temp_dir().join(format!("yl-helper-{}.bin", std::process::id()));
        std::fs::write(&path, b"abc").unwrap();
        let held = open_locked(&path).unwrap();
        assert!(std::fs::write(&path, b"xyz").is_err());
        assert!(std::fs::remove_file(&path).is_err());
        assert!(File::open(&path).is_ok());
        drop(held);
        std::fs::remove_file(&path).unwrap();
    }
}
