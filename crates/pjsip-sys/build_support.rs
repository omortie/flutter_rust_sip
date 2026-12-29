use sha2::{Digest, Sha256};
use std::{fs, path::Path};

pub const RELEASE: &str = "pre-compiled";

pub fn artifact_name(os: &str, arch: &str, abi: &str) -> Result<String, String> {
    let vendor = if arch == "x86_64" { "pc" } else { "unknown" };
    match (os, arch, abi) {
        ("linux", "x86_64" | "aarch64", "gnu") => Ok(format!("{arch}-{vendor}-linux-gnu.zip")),
        ("android", "x86_64" | "aarch64", _) => Ok(format!("{arch}-{vendor}-linux-android.zip")),
        ("windows", "x86_64", "msvc") => Ok("x86_64-x64-vc14-Release.zip".into()),
        _ => Err(format!(
            "No PJSIP prebuilt is configured for {arch}/{os}/{abi}"
        )),
    }
}

pub fn verify_archive(bytes: &[u8], sums: &str, name: &str) -> Result<(), String> {
    let expected = sums
        .lines()
        .find_map(|line| {
            let (hash, file) = line.split_once(char::is_whitespace)?;
            (file.trim().trim_start_matches('*') == name).then_some(hash)
        })
        .ok_or_else(|| format!("SHA256SUMS has no entry for {name}"))?;
    let actual = format!("{:x}", Sha256::digest(bytes));
    if !expected.eq_ignore_ascii_case(&actual) {
        return Err(format!(
            "SHA-256 mismatch for {name}: expected {expected}, got {actual}"
        ));
    }
    Ok(())
}

// Existing release ZIPs may contain directories; the linker expects flat libraries.
pub fn extract_archive(bytes: &[u8], destination: &Path) -> Result<(), Box<dyn std::error::Error>> {
    let mut archive = zip::ZipArchive::new(std::io::Cursor::new(bytes))?;
    let mut names = std::collections::HashSet::new();
    fs::create_dir_all(destination)?;
    for i in 0..archive.len() {
        let mut file = archive.by_index(i)?;
        if file.is_dir() {
            continue;
        }
        let path = file.enclosed_name().ok_or("Unsafe path in PJSIP archive")?;
        let name = path
            .file_name()
            .ok_or("Missing filename in PJSIP archive")?
            .to_owned();
        if !names.insert(name.clone()) {
            return Err(format!("Duplicate library filename in PJSIP archive: {name:?}").into());
        }
        let mut output = fs::File::create(destination.join(name))?;
        std::io::copy(&mut file, &mut output)?;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn selects_archives_from_target_including_android_on_windows() {
        assert_eq!(
            artifact_name("linux", "x86_64", "gnu").unwrap(),
            "x86_64-pc-linux-gnu.zip"
        );
        assert_eq!(
            artifact_name("linux", "aarch64", "gnu").unwrap(),
            "aarch64-unknown-linux-gnu.zip"
        );
        assert_eq!(
            artifact_name("android", "aarch64", "").unwrap(),
            "aarch64-unknown-linux-android.zip"
        );
        assert_eq!(
            artifact_name("android", "x86_64", "").unwrap(),
            "x86_64-pc-linux-android.zip"
        );
        assert_eq!(
            artifact_name("windows", "x86_64", "msvc").unwrap(),
            "x86_64-x64-vc14-Release.zip"
        );
        assert!(artifact_name("linux", "x86_64", "musl").is_err());
        assert!(artifact_name("macos", "aarch64", "").is_err());
    }

    #[test]
    fn requires_matching_checksum_and_exact_filename() {
        let digest = format!("{:x}", Sha256::digest(b"archive"));
        let sums = format!("{digest}  target.zip\n");
        assert!(verify_archive(b"archive", &sums, "target.zip").is_ok());
        assert!(verify_archive(b"archive", &format!("{digest} *target.zip"), "target.zip").is_ok());
        assert!(verify_archive(b"changed", &sums, "target.zip").is_err());
        assert!(verify_archive(b"archive", &sums, "other.zip").is_err());
    }

    #[test]
    fn extracts_nested_libraries_and_rejects_collisions_and_traversal() {
        use std::io::Write;
        let destination =
            std::env::temp_dir().join(format!("pjsip-prebuilt-test-{}", std::process::id()));
        let _ = fs::remove_dir_all(&destination);
        let make_zip = |names: &[&str]| {
            let mut writer = zip::ZipWriter::new(std::io::Cursor::new(Vec::new()));
            for name in names {
                writer
                    .start_file(*name, zip::write::SimpleFileOptions::default())
                    .unwrap();
                writer.write_all(b"library").unwrap();
            }
            writer.finish().unwrap().into_inner()
        };
        extract_archive(&make_zip(&["nested/libpj.a"]), &destination).unwrap();
        assert_eq!(fs::read(destination.join("libpj.a")).unwrap(), b"library");
        assert!(extract_archive(&make_zip(&["a/libpj.a", "b/libpj.a"]), &destination).is_err());
        assert!(extract_archive(&make_zip(&["../outside.a"]), &destination).is_err());
        fs::remove_dir_all(destination).unwrap();
    }
}
