extern crate pjsip as pj;

use log::debug;

use crate::core::types::PJSUAError;
use std::ffi::CString;

/// Owns the backing buffer of a borrowed PJSIP string. Keep this value alive
/// until the native call has copied the string into its own pool.
pub(crate) struct PjString(CString);

impl PjString {
    pub(crate) fn new(input: impl AsRef<str>) -> Result<Self, PJSUAError> {
        CString::new(input.as_ref()).map(Self).map_err(|_| {
            // Inputs may contain credentials; never echo their contents.
            PJSUAError::InputValueError("Input contained a null byte".into())
        })
    }

    pub(crate) fn as_pj_str(&self) -> pj::pj_str_t {
        pj::pj_str_t {
            ptr: self.0.as_ptr() as *mut _,
            slen: self.0.as_bytes().len() as _,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pj_string_keeps_utf8_buffer_alive_and_uses_byte_length() {
        for value in ["", "alice", "café"] {
            let owner = PjString::new(value).unwrap();
            let borrowed = owner.as_pj_str();
            assert_eq!(borrowed.slen as usize, value.len());
            assert_eq!(pj_str_to_string(borrowed), value);
            assert_eq!(unsafe { *borrowed.ptr.add(value.len()) }, 0);
        }
    }

    #[test]
    fn rejects_null_bytes_without_disclosing_credentials() {
        match PjString::new("secret\0password") {
            Err(PJSUAError::InputValueError(message)) => {
                assert_eq!(message, "Input contained a null byte");
            }
            _ => panic!("expected input validation error"),
        }
    }
}

pub fn pj_str_to_string(p: pj::pj_str_t) -> String {
    if p.ptr.is_null() || p.slen == 0 {
        return String::new();
    }
    let len = p.slen as usize;
    let bytes = unsafe { std::slice::from_raw_parts(p.ptr as *const u8, len) };
    String::from_utf8_lossy(bytes).into_owned()
}

pub fn error_exit(err_msg: &str) {
    debug!("Exiting PJSUA {}", err_msg);
    let err_cstring = CString::new("Error Here").expect("CString::new failed");
    let err = err_cstring.as_ptr();

    let thisfile_cstring = CString::new("main.rs").expect("CString::new failed");
    let thisfile = thisfile_cstring.as_ptr();

    unsafe { pj::pjsua_perror(thisfile, err, 2) };
    unsafe { pj::pjsua_destroy() };
    unsafe { pj::exit(1) };
}
