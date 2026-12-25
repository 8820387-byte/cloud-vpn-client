//! Finds out which program is on the other end of a loopback connection.

use std::net::SocketAddr;

#[derive(Debug, Clone)]
pub struct Caller {
    pid: u32,
}

#[cfg(windows)]
mod imp {
    use super::*;
    use std::ffi::OsString;
    use std::net::Ipv4Addr;
    use std::os::windows::ffi::OsStringExt;
    use std::path::{Path, PathBuf};
    use windows_sys::Win32::Foundation::{CloseHandle, ERROR_INSUFFICIENT_BUFFER, NO_ERROR};
    use windows_sys::Win32::NetworkManagement::IpHelper::{
        GetExtendedTcpTable, MIB_TCPROW_OWNER_PID, MIB_TCPTABLE_OWNER_PID, TCP_TABLE_OWNER_PID_ALL,
    };
    use windows_sys::Win32::System::Threading::{
        OpenProcess, QueryFullProcessImageNameW, PROCESS_QUERY_LIMITED_INFORMATION,
    };

    const AF_INET: u32 = 2;
    const STATE_LISTEN: u32 = 2;

    struct Row {
        state: u32,
        local: (Ipv4Addr, u16),
        remote: (Ipv4Addr, u16),
        pid: u32,
    }

    fn address(addr: u32, port: u32) -> (Ipv4Addr, u16) {
        // Both values are kept in network byte order.
        (
            Ipv4Addr::from(addr.to_ne_bytes()),
            u16::from_be(port as u16),
        )
    }

    fn tcp_rows() -> Vec<Row> {
        let mut size = 0u32;
        // The table can grow between the two calls, hence the retries.
        for _ in 0..6 {
            // u32 elements keep the buffer aligned for the table.
            let mut buffer = vec![0u32; size as usize / 4 + 1];
            let mut length = (buffer.len() * 4) as u32;
            let code = unsafe {
                GetExtendedTcpTable(
                    buffer.as_mut_ptr().cast(),
                    &mut length,
                    0,
                    AF_INET,
                    TCP_TABLE_OWNER_PID_ALL,
                    0,
                )
            };
            if code == ERROR_INSUFFICIENT_BUFFER {
                size = length + 4096;
                continue;
            }
            if code != NO_ERROR {
                return Vec::new();
            }
            let rows: &[MIB_TCPROW_OWNER_PID] = unsafe {
                let table = buffer.as_ptr().cast::<MIB_TCPTABLE_OWNER_PID>();
                std::slice::from_raw_parts(
                    std::ptr::addr_of!((*table).table).cast(),
                    (*table).dwNumEntries as usize,
                )
            };
            return rows
                .iter()
                .map(|row| Row {
                    state: row.dwState,
                    local: address(row.dwLocalAddr, row.dwLocalPort),
                    remote: address(row.dwRemoteAddr, row.dwRemotePort),
                    pid: row.dwOwningPid,
                })
                .collect();
        }
        Vec::new()
    }

    fn image_path(pid: u32) -> Option<PathBuf> {
        let mut buffer = vec![0u16; 32768];
        let mut length = buffer.len() as u32;
        let done = unsafe {
            let process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, pid);
            if process == 0 {
                return None;
            }
            let done = QueryFullProcessImageNameW(process, 0, buffer.as_mut_ptr(), &mut length);
            CloseHandle(process);
            done
        };
        (done != 0).then(|| PathBuf::from(OsString::from_wide(&buffer[..length as usize])))
    }

    fn same_directory(a: &Path, b: &Path) -> bool {
        let dir = |path: &Path| path.parent().and_then(|dir| dir.canonicalize().ok());
        matches!((dir(a), dir(b)), (Some(a), Some(b)) if a == b)
    }

    impl Caller {
        pub fn from_peer(peer: SocketAddr, helper_port: u16) -> Option<Caller> {
            let SocketAddr::V4(peer) = peer else {
                return None;
            };
            if !peer.ip().is_loopback() {
                return None;
            }
            let pid = tcp_rows()
                .into_iter()
                .find(|row| {
                    row.state != STATE_LISTEN
                        && row.local == (*peer.ip(), peer.port())
                        && row.remote == (Ipv4Addr::LOCALHOST, helper_port)
                })?
                .pid;
            let helper = std::env::current_exe().ok()?;
            same_directory(&image_path(pid)?, &helper).then_some(Caller { pid })
        }

        pub fn owns_listener(&self, port: u16) -> bool {
            let mut owners = tcp_rows()
                .into_iter()
                .filter(|row| {
                    row.state == STATE_LISTEN
                        && row.local.1 == port
                        && (row.local.0.is_loopback() || row.local.0.is_unspecified())
                })
                .peekable();
            owners.peek().is_some() && owners.all(|row| row.pid == self.pid)
        }
    }

    #[cfg(test)]
    mod tests {
        use super::*;
        use std::net::{TcpListener, TcpStream};

        #[test]
        fn recognises_this_process_and_its_listener() {
            let listener = TcpListener::bind("127.0.0.1:0").unwrap();
            let port = listener.local_addr().unwrap().port();
            let client = TcpStream::connect(("127.0.0.1", port)).unwrap();
            let caller = Caller::from_peer(client.local_addr().unwrap(), port).unwrap();
            assert_eq!(caller.pid, std::process::id());
            assert!(caller.owns_listener(port));
            assert!(!Caller { pid: caller.pid + 1 }.owns_listener(port));
            drop(listener);
            assert!(!caller.owns_listener(port));
        }

        #[test]
        fn refuses_remote_and_unknown_peers() {
            assert!(Caller::from_peer("192.0.2.1:5000".parse().unwrap(), 47890).is_none());
            assert!(Caller::from_peer("127.0.0.1:1".parse().unwrap(), 47890).is_none());
        }

        #[test]
        fn programs_elsewhere_are_not_in_our_directory() {
            let here = std::env::current_exe().unwrap();
            assert!(same_directory(&here, &here));
            assert!(!same_directory(Path::new("C:\\Windows\\explorer.exe"), &here));
        }
    }
}

#[cfg(not(windows))]
impl Caller {
    pub fn from_peer(_peer: SocketAddr, _helper_port: u16) -> Option<Caller> {
        None
    }

    pub fn owns_listener(&self, _port: u16) -> bool {
        let _ = self.pid;
        false
    }
}
