use std::{cell::RefCell, collections::HashMap, ffi::c_void, mem::MaybeUninit, ptr};

use pjsip as pj;

use super::{helpers, managers, pj_worker::get_pjsip_worker, types::PJSUAError};

struct WavCall {
    call_id: i32,
    player: pj::pjsua_player_id,
}

#[derive(Default)]
struct Playback {
    next_token: usize,
    calls: HashMap<usize, WavCall>,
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
    let token = PLAYBACK.with_borrow_mut(|playback| {
        playback.next_token += 1;
        playback.next_token
    });
    let player = create_player(path, token)?;
    match helpers::make_call(phone_number, domain, token) {
        Ok(call_id) => {
            PLAYBACK.with_borrow_mut(|playback| {
                playback.calls.insert(token, WavCall { call_id, player });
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

fn create_player(path: &str, token: usize) -> Result<pj::pjsua_player_id, PJSUAError> {
    let filename = pj::pj_str_t {
        ptr: path.as_ptr().cast_mut().cast(),
        slen: path.len() as _,
    };
    let mut player = -1;
    let status = unsafe {
        pj::pjsua_player_create(
            &filename,
            pj::pjmedia_file_player_option_PJMEDIA_FILE_NO_LOOP,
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
    get_pjsip_worker().execute(move || connect_player(token));
    true
}

pub fn state_changed(call_id: i32, state: pj::pjsip_inv_state) {
    let token = call_token(call_id);
    if token == 0 {
        return;
    }
    match state {
        pj::pjsip_inv_state_PJSIP_INV_STATE_CONFIRMED => {
            get_pjsip_worker().execute(move || connect_player(token));
        }
        pj::pjsip_inv_state_PJSIP_INV_STATE_DISCONNECTED => {
            get_pjsip_worker().execute(move || destroy_player(token));
        }
        _ => {}
    }
}

fn call_token(call_id: i32) -> usize {
    unsafe { pj::pjsua_call_get_user_data(call_id) as usize }
}

fn connect_player(token: usize) {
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
    let failure = match info.media_status {
        pj::pjsua_call_media_status_PJSUA_CALL_MEDIA_ACTIVE => {
            let status = unsafe {
                let source = pj::pjsua_player_get_conf_port(player);
                pj::pjsua_conf_connect(source, info.conf_slot)
            };
            (status != 0).then(|| format!("Could not route WAV playback (PJSIP {status})"))
        }
        pj::pjsua_call_media_status_PJSUA_CALL_MEDIA_NONE
        | pj::pjsua_call_media_status_PJSUA_CALL_MEDIA_ERROR => {
            Some("The answered call has no usable audio".to_owned())
        }
        _ => None,
    };
    if let Some(message) = failure {
        log::warn!("Call {call_id}: {message}");
        managers::push_call_error(call_id, message);
        finish_call(token);
    }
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
