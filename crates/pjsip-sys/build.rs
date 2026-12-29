mod build_support;

use std::{
    collections::HashSet,
    env, fs,
    path::{Path, PathBuf},
    time::Duration,
};

#[derive(Debug)]
struct IgnoreMacros(HashSet<String>);

impl bindgen::callbacks::ParseCallbacks for IgnoreMacros {
    fn will_parse_macro(&self, name: &str) -> bindgen::callbacks::MacroParsingBehavior {
        if self.0.contains(name) {
            bindgen::callbacks::MacroParsingBehavior::Ignore
        } else {
            bindgen::callbacks::MacroParsingBehavior::Default
        }
    }
}

fn main() {
    for path in [
        "wrapper.h",
        "config_site.h",
        "pjproject",
        "build_support.rs",
    ] {
        println!("cargo:rerun-if-changed={path}");
    }
    for name in [
        "PJSIP_SYS_PREBUILT_DIR",
        "ANDROID_NDK_HOME",
        "ANDROID_API_LEVEL",
    ] {
        println!("cargo:rerun-if-env-changed={name}");
    }
    let os = env::var("CARGO_CFG_TARGET_OS").unwrap();
    let arch = env::var("CARGO_CFG_TARGET_ARCH").unwrap();
    let abi = env::var("CARGO_CFG_TARGET_ENV").unwrap_or_default();
    let name =
        build_support::artifact_name(&os, &arch, &abi).unwrap_or_else(|error| panic!("{}", error));
    let root = PathBuf::from(env::var_os("CARGO_MANIFEST_DIR").unwrap());
    let out = PathBuf::from(env::var_os("OUT_DIR").unwrap());
    let libs = prepare_prebuilt(&name, &out);
    link_libraries(&os, &arch, &libs);
    generate_bindings(&root, &out, &os, &arch);
}

fn prepare_prebuilt(name: &str, out: &Path) -> PathBuf {
    let local = env::var_os("PJSIP_SYS_PREBUILT_DIR").map(PathBuf::from);
    let cache = out.join(build_support::RELEASE);
    fs::create_dir_all(&cache).expect("Cannot create PJSIP cache");
    let read = |filename: &str| -> Vec<u8> {
        if let Some(directory) = &local {
            let path = directory.join(filename);
            println!("cargo:rerun-if-changed={}", path.display());
            return fs::read(&path)
                .unwrap_or_else(|error| panic!("Cannot read {}: {error}", path.display()));
        }
        let path = cache.join(filename);
        if path.exists() {
            return fs::read(path).expect("Cannot read cached PJSIP artifact");
        }
        let url = format!(
            "https://github.com/omortie/flutter_rust_sip/releases/download/{}/{filename}",
            build_support::RELEASE
        );
        let bytes = reqwest::blocking::Client::builder()
            .timeout(Duration::from_secs(300)).build().unwrap()
            .get(&url).send().and_then(|response| response.error_for_status())
            .and_then(|response| response.bytes())
            .unwrap_or_else(|error| panic!("Cannot download {url}: {error}. Upload {name} and SHA256SUMS to release {}, or set PJSIP_SYS_PREBUILT_DIR to a directory containing them.", build_support::RELEASE));
        // Cache only after both files have been verified below.
        bytes.to_vec()
    };
    let sums = read("SHA256SUMS");
    let bytes = read(name);
    build_support::verify_archive(
        &bytes,
        std::str::from_utf8(&sums).expect("SHA256SUMS must be UTF-8"),
        name,
    )
    .unwrap_or_else(|error| {
        panic!(
            "{error}. Remove {} if the cached release is damaged.",
            cache.display()
        )
    });
    if local.is_none() {
        fs::write(cache.join(name), &bytes).expect("Cannot cache PJSIP archive");
        fs::write(cache.join("SHA256SUMS"), &sums).expect("Cannot cache PJSIP checksums");
    }
    let libs = cache.join("lib");
    if libs.exists() {
        fs::remove_dir_all(&libs).expect("Cannot clear extracted PJSIP libraries");
    }
    build_support::extract_archive(&bytes, &libs).expect("Cannot extract PJSIP archive");
    libs
}

fn link_libraries(os: &str, arch: &str, libs: &Path) {
    println!("cargo:rustc-link-search=native={}", libs.display());
    if os == "windows" {
        println!("cargo:rustc-link-lib=static=libpjproject-x86_64-x64-vc14-Release");
        for library in ["ole32", "oleaut32", "winmm", "ws2_32", "iphlpapi"] {
            println!("cargo:rustc-link-lib={library}");
        }
        return;
    }
    let vendor = if arch == "x86_64" { "pc" } else { "unknown" };
    let suffix = if os == "android" { "android" } else { "gnu" };
    // Preserve the existing prebuilt libraries and their link order.
    let libraries = if os == "android" {
        vec![
            "pjsua",
            "pjsip",
            "pjsip-simple",
            "pjsip-ua",
            "pj",
            "pjmedia",
            "pjmedia-codec",
            "pjmedia-videodev",
            "pjmedia-audiodev",
            "pjsdp",
            "pjnath",
            "pjlib-util",
            "gsmcodec",
            "resample",
            "srtp",
            "speex",
            "ilbccodec",
            "g7221codec",
            "webrtc",
            "yuv",
        ]
    } else {
        vec![
            "pjsua",
            "pjsip",
            "pjsip-simple",
            "pjsua2",
            "pjsip-ua",
            "pj",
            "pjmedia",
            "pjmedia-codec",
            "pjmedia-videodev",
            "pjmedia-audiodev",
            "pjnath",
            "pjlib-util",
            "gsmcodec",
            "resample",
            "srtp",
            "speex",
            "ilbccodec",
            "g7221codec",
            "webrtc",
            "yuv",
        ]
    };
    for library in libraries {
        let name = format!("{library}-{arch}-{vendor}-linux-{suffix}");
        assert!(
            libs.join(format!("lib{name}.a")).is_file(),
            "PJSIP archive is missing lib{}.a",
            name
        );
        println!("cargo:rustc-link-lib=static={name}");
    }
    let system = if os == "android" {
        vec![
            "c",
            "m",
            "log",
            "OpenSLES",
            "c++_shared",
            "dl",
            "mediandk",
            "GLESv2",
            "EGL",
            "android",
        ]
    } else {
        vec!["ssl", "crypto", "z", "asound", "uuid"]
    };
    for library in system {
        println!("cargo:rustc-link-lib={library}");
    }
}

fn generate_bindings(root: &Path, out: &Path, os: &str, arch: &str) {
    // config.h includes <pj/config_site.h>; stage it without modifying vendored headers.
    fs::create_dir_all(out.join("include/pj")).unwrap();
    fs::copy(
        root.join("config_site.h"),
        out.join("include/pj/config_site.h"),
    )
    .unwrap();
    let ignored = [
        "FP_NORMAL",
        "FP_SUBNORMAL",
        "FP_ZERO",
        "FP_INFINITE",
        "FP_NAN",
        "IPPORT_RESERVED",
    ];
    let mut builder = bindgen::Builder::default()
        .clang_arg(format!("-I{}", out.join("include").display()))
        .header(root.join("wrapper.h").to_str().unwrap())
        .parse_callbacks(Box::new(IgnoreMacros(
            ignored.iter().map(|name| name.to_string()).collect(),
        )));
    for component in ["pjlib", "pjsip", "pjlib-util", "pjmedia", "pjnath"] {
        builder = builder.clang_arg(format!(
            "-I{}",
            root.join("pjproject")
                .join(component)
                .join("include")
                .display()
        ));
    }
    if os == "android" {
        let api = env::var("ANDROID_API_LEVEL").unwrap_or_else(|_| "35".into());
        builder = builder
            .clang_args([
                "-DANDROID=1",
                "-D_FORTIFY_SOURCE=2",
                "-D__ANDROID_UNAVAILABLE_SYMBOLS_ARE_WEAK__",
                "-DPJ_IS_LITTLE_ENDIAN=1",
                "-DPJ_IS_BIG_ENDIAN=0",
            ])
            .clang_arg(format!("--target={arch}-none-linux-android{api}"));
        if let Some(ndk) = env::var_os("ANDROID_NDK_HOME") {
            let host = if cfg!(target_os = "windows") {
                "windows-x86_64"
            } else if cfg!(target_os = "macos") {
                "darwin-x86_64"
            } else {
                "linux-x86_64"
            };
            builder = builder.clang_arg(format!(
                "--sysroot={}",
                PathBuf::from(ndk)
                    .join("toolchains/llvm/prebuilt")
                    .join(host)
                    .join("sysroot")
                    .display()
            ));
        }
    }
    builder
        .generate()
        .expect("Unable to generate PJSIP bindings")
        .write_to_file(out.join("bindings.rs"))
        .expect("Cannot write PJSIP bindings");
}
