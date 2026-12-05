use std::fs;
use std::path::{Path, PathBuf};

use serde_json::Value;

pub(super) fn select_vectors(root: &Path, version: &str) -> Result<PathBuf, String> {
    let spec = root.join("spec");
    let data = fs::read_to_string(spec.join("contract-versions.json"))
        .map_err(|error| error.to_string())?;
    let catalog: Value = serde_json::from_str(&data).map_err(|error| error.to_string())?;
    if catalog["schema"].as_u64() != Some(1) {
        return Err("unsupported contract catalog schema".into());
    }
    let versions = catalog["versions"]
        .as_object()
        .ok_or("missing contract versions")?;
    let active =
        fs::read_to_string(spec.join("SPEC_VERSION")).map_err(|error| error.to_string())?;
    let selected: Vec<_> = versions
        .iter()
        .filter(|(_, entry)| entry["status"].as_str() == Some("active"))
        .map(|(key, _)| key.as_str())
        .collect();
    if selected != vec![active.trim()] {
        return Err("contract catalog does not match SPEC_VERSION".into());
    }
    let entry = versions
        .get(version)
        .ok_or("unknown SDK contract version")?;
    if !matches!(entry["status"].as_str(), Some("active" | "supported")) {
        return Err("SDK contract is not active or supported".into());
    }
    let path = entry["vectors"]
        .as_str()
        .filter(|path| !path.is_empty())
        .ok_or("missing contract vector directory")?;
    let vectors = spec
        .join(path)
        .canonicalize()
        .map_err(|error| error.to_string())?;
    let base = spec.canonicalize().map_err(|error| error.to_string())?;
    if !vectors.starts_with(base) || !vectors.is_dir() {
        return Err("invalid contract vector directory".into());
    }
    Ok(vectors)
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;
    use std::sync::atomic::{AtomicUsize, Ordering};

    static SEQUENCE: AtomicUsize = AtomicUsize::new(0);

    struct Fixture(PathBuf);

    impl Fixture {
        fn new() -> Self {
            let root = std::env::temp_dir().join(format!(
                "praxo-rust-contract-{}-{}",
                std::process::id(),
                SEQUENCE.fetch_add(1, Ordering::Relaxed)
            ));
            fs::create_dir_all(root.join("spec").join("vectors")).expect("fixture");
            fs::write(root.join("spec").join("SPEC_VERSION"), "0.3.0").expect("version");
            Self(root)
        }

        fn catalog(&self, entry: Value) {
            let catalog = json!({"schema": 1, "versions": {
                "0.2.0": entry,
                "0.3.0": {"status": "active", "vectors": "new-vectors"}
            }});
            fs::write(
                self.0.join("spec").join("contract-versions.json"),
                serde_json::to_vec(&catalog).expect("json"),
            )
            .expect("catalog");
        }
    }

    impl Drop for Fixture {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    #[test]
    fn old_contract_survives_new_active_version() {
        let fixture = Fixture::new();
        fixture.catalog(json!({"status": "supported", "vectors": "vectors"}));
        let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../spec/vectors-0.2.0");
        for entry in fs::read_dir(source).expect("source vectors") {
            let entry = entry.expect("entry");
            if entry
                .path()
                .extension()
                .is_some_and(|extension| extension == "json")
            {
                fs::copy(
                    entry.path(),
                    fixture.0.join("spec/vectors").join(entry.file_name()),
                )
                .expect("copy vector");
            }
        }
        assert!(super::super::run::run_all_at_version(&fixture.0, "0.2.0").is_empty());
        let file = fixture.0.join("spec/vectors/toolcall.json");
        let original: Value =
            serde_json::from_slice(&fs::read(&file).expect("vector")).expect("json");
        for mutation in ["version", "unknown", "empty", "duplicate"] {
            let mut vector = original.clone();
            match mutation {
                "version" => vector["specVersion"] = json!("9.0.0"),
                "unknown" => vector["group"] = json!("unknown"),
                "empty" => vector["vectors"] = json!([]),
                "duplicate" => {
                    let duplicate = vector["vectors"][0].clone();
                    vector["vectors"]
                        .as_array_mut()
                        .expect("array")
                        .push(duplicate);
                }
                _ => unreachable!(),
            }
            fs::write(&file, serde_json::to_vec(&vector).expect("json")).expect("write");
            assert!(
                !super::super::run::run_all_at_version(&fixture.0, "0.2.0").is_empty(),
                "{mutation}"
            );
        }
        fs::remove_file(&file).expect("remove");
        assert!(super::super::run::run_all_at_version(&fixture.0, "0.2.0")
            .iter()
            .any(|failure| failure.contains("missing required vector group")));
    }

    #[test]
    fn invalid_contracts_fail_closed() {
        let fixture = Fixture::new();
        assert!(!super::super::run::run_all_at_version(&fixture.0, "0.2.0").is_empty());
        for entry in [
            Value::Null,
            json!({"status": "proposed"}),
            json!({"status": "supported", "vectors": ""}),
            json!({"status": "supported", "vectors": ".."}),
        ] {
            fixture.catalog(entry);
            assert!(select_vectors(&fixture.0, crate::SPEC_VERSION).is_err());
        }
        fixture.catalog(json!({"status": "supported", "vectors": "vectors"}));
        assert!(select_vectors(&fixture.0, "9.0.0").is_err());
        fs::write(fixture.0.join("spec/SPEC_VERSION"), "9.0.0").expect("version");
        assert!(select_vectors(&fixture.0, crate::SPEC_VERSION).is_err());
    }
}
