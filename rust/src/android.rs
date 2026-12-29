use std::{ptr, sync::OnceLock};

use jni_sys::{jboolean, jclass, JNIEnv, JNI_FALSE, JNI_OK, JNI_TRUE};

use crate::core::types::PJSUAError;

static JAVA_VM: OnceLock<()> = OnceLock::new();

// Dart's native-asset loader uses dlopen, which does not invoke JNI_OnLoad.
// The Android plugin calls this from a Java thread before Dart can use PJSUA.
// PJSIP needs the process VM even for registration: its Android GUID backend
// calls java.util.UUID when generating Call-IDs, tags, and other identifiers.
#[no_mangle]
pub unsafe extern "system" fn Java_dev_omortie_flutterrustsip_FlutterRustSipPlugin_initializeNative(
    env: *mut JNIEnv,
    _class: jclass,
) -> jboolean {
    if env.is_null() || (*env).is_null() {
        return JNI_FALSE;
    }
    let get_java_vm = match (**env).GetJavaVM {
        Some(function) => function,
        None => return JNI_FALSE,
    };
    let mut vm = ptr::null_mut();
    if get_java_vm(env, &mut vm) != JNI_OK || vm.is_null() {
        return JNI_FALSE;
    }
    // All engines in this process share one VM. Publish it only once so engine
    // attachment cannot race with PJSIP worker threads reading the C global.
    JAVA_VM.get_or_init(|| pjsip::pj_jni_set_jvm(vm.cast()));
    JNI_TRUE
}

pub(crate) fn require_java_vm() -> Result<(), PJSUAError> {
    if JAVA_VM.get().is_none() {
        return Err(PJSUAError::InitializationError(
            "Android JVM is not initialized; register FlutterRustSipPlugin before using PJSUA"
                .into(),
        ));
    }
    Ok(())
}
