use std::{cell::RefCell, collections::HashMap, ffi::c_void, mem::MaybeUninit, ptr};

use pjsip as pj;

use super::{helpers, managers, pj_worker::get_pjsip_worker, types::PJSUAError};

const MEDIA_TIMEOUT_MS: u32 = 5_000;

struct WavCall {
    call_id: i32,
    player: pj::pjsua_player_id,
    connected_slot: Option<pj::pjsua_conf_port_id>,
    media_timer: Option<usize>,
}

#[derive(Default)]
struct Playback {
    next_token: usize,
    calls: HashMap<usize, WavCall>,
}

impl Playback {
    fn new_token(&mut self) -> usize {
        self.next_token += 1;
        self.next_token
    }
}

// Only the PJSIP worker owns players. Callbacks enqueue work and pass an opaque
// token, so a late callback cannot act on a recycled SIP call or player ID.
thread_local! {
    static PLAYBACK: RefCell<Playback> = RefCell::default();
}

pub fn make_call(phone_number: &str, domain: &str, path: &str) -> Result<i32, PJSUAError> {
    if path.is_empty() || path.contains('\0') {
        return Err(PJSUAError::InputValueError("Invalid WAV file path".into()));
    }
    let token = PLAYBACK.with_borrow_mut(Playback::new_token);
    let player = create_player(path, token)?;
    match ensure_wav_clock().and_then(|()| helpers::make_call(phone_number, domain, token)) {
        Ok(call_id) => {
            PLAYBACK.with_borrow_mut(|playback| {
                playback.calls.insert(
                    token,
                    WavCall {
                        call_id,
                        player,
                        connected_slot: None,
                        media_timer: None,
                    },
                );
            });
            managers::track_outgoing_call(call_id);
            Ok(call_id)
        }
        Err(error) => {
            unsafe { pj::pjsua_player_destroy(player) };
            Err(error)
        }
    }
}

fn ensure_wav_clock() -> Result<(), PJSUAError> {
    let mut capture = 0;
    unsafe { pj::pjsua_get_snd_dev(&mut capture, ptr::null_mut()) };
    // Keep an active live device, or reuse the null clock for concurrent WAV calls.
    if capture == pj::pjsua_snd_dev_id_PJSUA_SND_NULL_DEV
        || unsafe { pj::pjsua_snd_is_active() != 0 && pj::pjsua_call_get_count() > 0 }
    {
        return Ok(());
    }

    let status = unsafe { pj::pjsua_set_null_snd_dev() };
    if status != 0 {
        return Err(PJSUAError::CallCreationError(format!(
            "Could not start WAV audio clock (PJSIP {status})"
        )));
    }
    Ok(())
}

fn create_player(path: &str, token: usize) -> Result<pj::pjsua_player_id, PJSUAError> {
    let filename = pj::pj_str_t {
        ptr: path.as_ptr().cast_mut().cast(),
        slen: path.len() as _,
    };
    let mut player = -1;
    let status = unsafe {
        pj::pjsua_player_create(
            &filename,
            pj::pjmedia_file_player_option_PJMEDIA_FILE_NO_LOOP as _,
            &mut player,
        )
    };
    if status != 0 {
        return Err(PJSUAError::InputValueError(format!(
            "Could not open mono 16-bit PCM WAV file (PJSIP {status})"
        )));
    }

    let mut port = ptr::null_mut();
    let mut status = unsafe { pj::pjsua_player_get_port(player, &mut port) };
    if status == 0 {
        status =
            unsafe { pj::pjmedia_wav_player_set_eof_cb2(port, token as *mut c_void, Some(on_eof)) };
    }
    if status != 0 {
        unsafe { pj::pjsua_player_destroy(player) };
        return Err(PJSUAError::CallCreationError(format!(
            "Could not prepare WAV playback (PJSIP {status})"
        )));
    }
    Ok(player)
}

pub fn media_changed(call_id: i32) -> bool {
    let token = call_token(call_id);
    if token == 0 {
        return false;
    }
    get_pjsip_worker().execute(move || connect_player(token, false));
    true
}

pub fn state_changed(call_id: i32, state: pj::pjsip_inv_state) {
    let token = call_token(call_id);
    if token == 0 {
        return;
    }
    match state {
        pj::pjsip_inv_state_PJSIP_INV_STATE_CONFIRMED => {
            get_pjsip_worker().execute(move || connect_player(token, false));
        }
        pj::pjsip_inv_state_PJSIP_INV_STATE_DISCONNECTED => {
            get_pjsip_worker().execute(move || destroy_player(token));
        }
        _ => {}
    }
}

pub(super) fn call_token(call_id: i32) -> usize {
    unsafe { pj::pjsua_call_get_user_data(call_id) as usize }
}

fn connect_player(token: usize, timed_out: bool) {
    let Some((call_id, player)) = PLAYBACK.with_borrow(|playback| {
        playback
            .calls
            .get(&token)
            .map(|call| (call.call_id, call.player))
    }) else {
        return;
    };
    if call_token(call_id) != token {
        return;
    }
    let mut info = MaybeUninit::uninit();
    if unsafe { pj::pjsua_call_get_info(call_id, info.as_mut_ptr()) } != 0 {
        return;
    }
    let info = unsafe { info.assume_init() };
    if info.state != pj::pjsip_inv_state_PJSIP_INV_STATE_CONFIRMED {
        return;
    }
    let source = unsafe { pj::pjsua_player_get_conf_port(player) };
    let can_send = info.media_status == pj::pjsua_call_media_status_PJSUA_CALL_MEDIA_ACTIVE
        && (info.media_dir & pj::pjmedia_dir_PJMEDIA_DIR_ENCODING) != 0
        && info.conf_slot >= 0;
    if can_send {
        let status = unsafe { pj::pjsua_conf_connect(source, info.conf_slot) };
        if status != 0 {
            fail_call(
                token,
                call_id,
                format!("Could not route WAV playback (PJSIP {status})"),
            );
            return;
        }
        PLAYBACK.with_borrow_mut(|playback| {
            let call = playback.calls.get_mut(&token).unwrap();
            call.connected_slot = Some(info.conf_slot);
            call.media_timer = None;
        });
        return;
    }

    let slot = PLAYBACK.with_borrow_mut(|playback| {
        playback
            .calls
            .get_mut(&token)
            .unwrap()
            .connected_slot
            .take()
    });
    if let Some(slot) = slot {
        // A re-INVITE may have already removed the old port.
        unsafe { pj::pjsua_conf_disconnect(source, slot) };
    }
    if timed_out || info.media_status == pj::pjsua_call_media_status_PJSUA_CALL_MEDIA_ERROR {
        fail_call(
            token,
            call_id,
            "The answered call has no usable outbound audio".into(),
        );
    } else {
        wait_for_media(token, call_id);
    }
}

fn wait_for_media(token: usize, call_id: i32) {
    let timer = PLAYBACK.with_borrow_mut(|playback| {
        if playback.calls[&token].media_timer.is_some() {
            return None;
        }
        let timer = playback.new_token();
        playback.calls.get_mut(&token).unwrap().media_timer = Some(timer);
        Some(timer)
    });
    let Some(timer) = timer else {
        return;
    };
    let status = unsafe {
        pj::pjsua_schedule_timer2_dbg(
            Some(on_media_timeout),
            timer as *mut c_void,
            MEDIA_TIMEOUT_MS,
            concat!(file!(), "\0").as_ptr().cast(),
            line!() as _,
        )
    };
    if status != 0 {
        fail_call(
            token,
            call_id,
            format!("Could not schedule WAV media timeout (PJSIP {status})"),
        );
    }
}

unsafe extern "C" fn on_media_timeout(timer: *mut c_void) {
    let timer = timer as usize;
    get_pjsip_worker().execute(move || {
        let token = PLAYBACK.with_borrow(|playback| {
            playback
                .calls
                .iter()
                .find_map(|(&token, call)| (call.media_timer == Some(timer)).then_some(token))
        });
        if let Some(token) = token {
            connect_player(token, true);
        }
    });
}

fn fail_call(token: usize, call_id: i32, message: String) {
    log::warn!("Call {call_id}: {message}");
    managers::push_call_error(call_id, message);
    finish_call(token);
}

unsafe extern "C" fn on_eof(_port: *mut pj::pjmedia_port, token: *mut c_void) {
    let token = token as usize;
    get_pjsip_worker().execute(move || finish_call(token));
}

fn finish_call(token: usize) {
    let call_id =
        PLAYBACK.with_borrow(|playback| playback.calls.get(&token).map(|call| call.call_id));
    if let Some(call_id) = call_id {
        if call_token(call_id) == token {
            if let Err(error) = helpers::hangup_call(call_id) {
                log::warn!("Could not end WAV call {call_id}: {error}");
            }
        }
    }
    destroy_player(token);
}

fn destroy_player(token: usize) {
    if let Some(call) = PLAYBACK.with_borrow_mut(|playback| playback.calls.remove(&token)) {
        unsafe { pj::pjsua_player_destroy(call.player) };
    }
}

pub fn clear_players() {
    // PJSUA destroys its conference players when the library is shut down.
    PLAYBACK.with_borrow_mut(|playback| playback.calls.clear());
}
