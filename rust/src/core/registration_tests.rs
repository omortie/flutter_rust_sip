//! Run separately: PJSUA is process-global and other tests require it stopped.
use super::*;
use std::{
    net::UdpSocket,
    sync::{
        atomic::{AtomicBool, Ordering},
        Arc,
    },
    time::{Duration, Instant},
};

struct Registrar {
    address: String,
    stop: Arc<AtomicBool>,
    thread: Option<std::thread::JoinHandle<()>>,
}

impl Registrar {
    fn new() -> Self {
        let socket = UdpSocket::bind("127.0.0.1:0").unwrap();
        socket
            .set_read_timeout(Some(Duration::from_millis(100)))
            .unwrap();
        let address = socket.local_addr().unwrap().to_string();
        let stop = Arc::new(AtomicBool::new(false));
        let stopped = stop.clone();
        let thread = std::thread::spawn(move || {
            let mut buffer = [0; 8192];
            while !stopped.load(Ordering::Relaxed) {
                let (length, peer) = match socket.recv_from(&mut buffer) {
                    Ok(packet) => packet,
                    Err(error)
                        if matches!(
                            error.kind(),
                            std::io::ErrorKind::WouldBlock | std::io::ErrorKind::TimedOut
                        ) =>
                    {
                        continue
                    }
                    Err(error) => panic!("registrar receive: {}", error),
                };
                let request = std::str::from_utf8(&buffer[..length]).unwrap();
                assert!(request.starts_with("REGISTER "));
                let headers: Vec<_> = request.split("\r\n").collect();
                let header = |name: &str| -> &str {
                    headers
                        .iter()
                        .find_map(|line| {
                            let (key, value) = line.split_once(':')?;
                            key.eq_ignore_ascii_case(name).then_some(value.trim())
                        })
                        .unwrap()
                };
                let authenticated = headers
                    .iter()
                    .any(|line| line.starts_with("Authorization: Digest "));
                let anonymous = !header("To").contains("alice@");
                let success = authenticated || anonymous;
                let status = if success {
                    "200 OK"
                } else {
                    "401 Unauthorized"
                };
                let mut response = format!(
                    "SIP/2.0 {status}\r\nVia: {}\r\nFrom: {}\r\nTo: {};tag=registrar\r\nCall-ID: {}\r\nCSeq: {}\r\n",
                    header("Via"), header("From"), header("To"), header("Call-ID"), header("CSeq"),
                );
                if success {
                    response.push_str(&format!(
                        "Contact: {}\r\nExpires: 300\r\n",
                        header("Contact")
                    ));
                } else {
                    response.push_str("WWW-Authenticate: Digest realm=\"local-test\", nonce=\"registration-test\", algorithm=MD5, qop=\"auth\"\r\n");
                }
                response.push_str("Content-Length: 0\r\n\r\n");
                socket.send_to(response.as_bytes(), peer).unwrap();
            }
        });
        Self {
            address,
            stop,
            thread: Some(thread),
        }
    }
}

impl Drop for Registrar {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::Relaxed);
        self.thread.take().unwrap().join().unwrap();
    }
}

struct Pjsua;
impl Drop for Pjsua {
    fn drop(&mut self) {
        unsafe {
            pj_sys::pjsua_destroy();
        }
    }
}

#[test]
#[ignore = "uses process-global PJSUA; run with --ignored --test-threads=1"]
fn registers_accounts_and_reports_invalid_uri() {
    let registrar = Registrar::new();
    init(OnIncommingCall::Ignore, String::new(), LogLevel::Error).unwrap();
    let _pjsua = Pjsua;
    add_transport(0, TransportMode::UDP).unwrap();
    assert_eq!(unsafe { pj_sys::pjsua_set_null_snd_dev() }, 0);
    start_pjsua().unwrap();

    for (username, password) in [
        ("alice", "test-password"),
        ("", ""),
        ("alice", "another-password"),
    ] {
        // The helper releases all temporary config and strings before responses arrive.
        let account =
            account_setup(registrar.address.clone(), username.into(), password.into()).unwrap();
        let deadline = Instant::now() + Duration::from_secs(5);
        loop {
            let mut info = MaybeUninit::<pj_sys::pjsua_acc_info>::zeroed();
            assert_eq!(
                unsafe { pj_sys::pjsua_acc_get_info(account, info.as_mut_ptr()) },
                0
            );
            if unsafe { info.assume_init() }.status == 200 {
                break;
            }
            assert!(Instant::now() < deadline, "registration did not complete");
            std::thread::sleep(Duration::from_millis(20));
        }
        assert_eq!(unsafe { pj_sys::pjsua_acc_del(account) }, 0);
    }
    let error = account_setup("invalid host".into(), "alice".into(), "secret".into()).unwrap_err();
    match error {
        PJSUAError::AccountCreationError(message) => assert!(message.contains("PJSIP ")),
        other => panic!("expected native account error, got {:?}", other),
    }
    assert!(matches!(
        account_setup(
            registrar.address.clone(),
            "alice".into(),
            "secret\0value".into()
        ),
        Err(PJSUAError::InputValueError(_))
    ));

    // Exhaust the native slots, reject further requests without entering the
    // aborting C function, then verify freeing one slot permits another account.
    let mut accounts = Vec::new();
    for _ in 0..ACCOUNT_LIMIT {
        accounts
            .push(account_setup(registrar.address.clone(), String::new(), String::new()).unwrap());
    }
    for _ in 0..3 {
        match account_setup(registrar.address.clone(), String::new(), String::new()) {
            Err(PJSUAError::AccountCreationError(message)) => {
                assert!(
                    message.contains(&format!("all {} account slots are in use", ACCOUNT_LIMIT))
                );
            }
            other => panic!("expected capacity error, got {:?}", other),
        }
        assert_eq!(unsafe { pj_sys::pjsua_acc_get_count() }, ACCOUNT_LIMIT);
    }
    assert_eq!(unsafe { pj_sys::pjsua_acc_del(accounts.pop().unwrap()) }, 0);
    accounts.push(account_setup(registrar.address.clone(), String::new(), String::new()).unwrap());
    for account in accounts {
        assert_eq!(unsafe { pj_sys::pjsua_acc_del(account) }, 0);
    }
}
