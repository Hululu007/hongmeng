//! Runtime overrides for the Hongguo (aid 8662) upstream line: the A/B
//! route hosts and the small set of signing-envelope / device-profile
//! constants that drift upstream.
//!
//! The shell app syncs these from public upstream sources (a routes.json
//! line file plus protocol constants published in upstream source trees),
//! validates every value against a fixed whitelist, and pushes the result
//! here through the `/api/v1/hongguo/upstream` dispatch route. This module
//! re-validates everything it is handed (never trust a single side) and
//! serves *effective* values to the signing stacks: an override wins when
//! present, otherwise the caller's compiled-in baseline is returned
//! unchanged, so an unsynced build behaves byte-identically to before.
//!
//! Only data is consumed from upstream (endpoint hosts, numeric/string
//! constants); signing algorithms and parsing logic always stay in-tree.

use std::sync::{OnceLock, RwLock};

use serde::{Deserialize, Serialize};

/// One route entry: an upstream endpoint host plus the path it was
/// published with. The path is kept for validation/bookkeeping; this
/// shell's own playback doors keep their compiled-in paths and consume
/// only the host (see the batch report for the rationale).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct HgRoute {
    #[serde(default)]
    pub id: String,
    pub host: String,
    pub path: String,
}

/// The syncable protocol constants. Every field is optional: a missing
/// or invalid field simply never overrides the compiled baseline.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct HgProtocol {
    #[serde(default, rename = "field21")]
    pub field21: Option<i64>,
    #[serde(default, rename = "flagsHex")]
    pub flags_hex: Option<String>,
    #[serde(default, rename = "versionCode")]
    pub version_code: Option<String>,
    #[serde(default, rename = "versionName")]
    pub version_name: Option<String>,
    #[serde(default)]
    pub channel: Option<String>,
    #[serde(default, rename = "deviceType")]
    pub device_type: Option<String>,
    #[serde(default, rename = "deviceBrand")]
    pub device_brand: Option<String>,
    #[serde(default, rename = "osVersion")]
    pub os_version: Option<String>,
    #[serde(default, rename = "osApi")]
    pub os_api: Option<String>,
}

/// The full override bundle as pushed by the app layer.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct HgConfig {
    #[serde(default)]
    pub routes: Vec<HgRoute>,
    #[serde(default)]
    pub protocol: HgProtocol,
}

/// Built-in baseline routes (the A/B hosts every Hongguo door is compiled
/// with). Synced routes are always merged with these: a remote file can
/// re-point a slot but can never delete the built-in pair.
pub fn builtin_routes() -> Vec<HgRoute> {
    vec![
        HgRoute {
            id: "a".to_string(),
            host: "api5-normal-sinfonlinea.fqnovel.com".to_string(),
            path: "/reading/bookapi/video_tab/video_model/v1/".to_string(),
        },
        HgRoute {
            id: "b".to_string(),
            host: "api5-normal-sinfonlineb.fqnovel.com".to_string(),
            path: "/reading/bookapi/video_tab/video_model/v1/".to_string(),
        },
    ]
}

/// field21 values upstream has proven stale (the SDK default the server
/// now answers with HTTP 200 and an empty body).
const STALE_FIELD21: i64 = 312;
/// flags values upstream has proven stale (same failure mode).
const STALE_FLAGS_HEX: &str = "4480000000000000";

pub fn valid_field21(value: i64) -> bool {
    (200..=500).contains(&value) && value != STALE_FIELD21
}

pub fn valid_flags_hex(value: &str) -> bool {
    value.len() == 16
        && value.bytes().all(|b| b.is_ascii_hexdigit())
        && value.to_ascii_lowercase() != STALE_FLAGS_HEX
}

pub fn valid_version_code(value: &str) -> bool {
    value.len() == 5
        && value.bytes().all(|b| b.is_ascii_digit())
        && value
            .parse::<i64>()
            .is_ok_and(|n| (74000..=79999).contains(&n))
}

pub fn valid_version_name(value: &str) -> bool {
    let parts: Vec<&str> = value.split('.').collect();
    if parts.len() != 4 {
        return false;
    }
    let nums: Option<Vec<i64>> = parts.iter().map(|p| p.parse::<i64>().ok()).collect();
    match nums {
        Some(n) => n[0] == 7 && n[1] >= 4,
        None => false,
    }
}

fn valid_token(value: &str, min: usize, max: usize) -> bool {
    value.len() >= min
        && value.len() <= max
        && value
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-')
}

fn valid_digits(value: &str, min: usize, max: usize) -> bool {
    value.len() >= min && value.len() <= max && value.bytes().all(|b| b.is_ascii_digit())
}

/// Drops every protocol field that fails its whitelist rule. A field that
/// survives is kept verbatim (flags are normalised to lower case).
pub fn sanitize_protocol(mut p: HgProtocol) -> HgProtocol {
    if p.field21.is_some_and(|v| !valid_field21(v)) {
        p.field21 = None;
    }
    if let Some(f) = &p.flags_hex {
        if valid_flags_hex(f) {
            p.flags_hex = Some(f.to_ascii_lowercase());
        } else {
            p.flags_hex = None;
        }
    }
    if p.version_code
        .as_deref()
        .is_some_and(|v| !valid_version_code(v))
    {
        p.version_code = None;
    }
    if p.version_name
        .as_deref()
        .is_some_and(|v| !valid_version_name(v))
    {
        p.version_name = None;
    }
    if p.channel.as_deref().is_some_and(|v| !valid_token(v, 2, 32)) {
        p.channel = None;
    }
    if p.device_type
        .as_deref()
        .is_some_and(|v| !valid_token(v, 3, 32))
    {
        p.device_type = None;
    }
    if p.device_brand
        .as_deref()
        .is_some_and(|v| !valid_token(v, 2, 24))
    {
        p.device_brand = None;
    }
    if p.os_version
        .as_deref()
        .is_some_and(|v| !valid_digits(v, 1, 2))
    {
        p.os_version = None;
    }
    if p.os_api.as_deref().is_some_and(|v| !valid_digits(v, 2, 2)) {
        p.os_api = None;
    }
    p
}

/// Validates one route entry. Returns the normalised entry (host lower
/// cased, default id filled) or `None` when the entry is not a Hongguo
/// video-model route we may consume.
pub fn validate_route(id: &str, host: &str, path: &str) -> Option<HgRoute> {
    let host = host.trim().to_ascii_lowercase();
    let path = path.trim();
    if host.is_empty() || !host.ends_with(".fqnovel.com") {
        return None;
    }
    if !path.contains("video_tab/video_model") {
        return None;
    }
    let id = if id.trim().is_empty() {
        if host.contains("sinfonlinea") {
            "a"
        } else {
            "upstream"
        }
    } else {
        id.trim()
    };
    Some(HgRoute {
        id: id.to_string(),
        host,
        path: if path.starts_with('/') {
            path.to_string()
        } else {
            format!("/{path}")
        },
    })
}

/// Merges synced routes with the built-in pair (built-ins always survive),
/// de-duplicated by host+path, capped at 8 entries, synced order first.
pub fn merge_routes(synced: &[HgRoute]) -> Vec<HgRoute> {
    let mut out: Vec<HgRoute> = Vec::new();
    for route in synced.iter().chain(builtin_routes().iter()) {
        if let Some(clean) = validate_route(&route.id, &route.host, &route.path) {
            if !out
                .iter()
                .any(|r| r.host == clean.host && r.path == clean.path)
            {
                out.push(clean);
            }
        }
        if out.len() >= 8 {
            break;
        }
    }
    out
}

fn parse_flags_hex(value: &str) -> Option<[u8; 8]> {
    if !valid_flags_hex(value) {
        return None;
    }
    let bytes = value.as_bytes();
    let mut out = [0u8; 8];
    for i in 0..8 {
        let hi = (bytes[2 * i] as char).to_digit(16)?;
        let lo = (bytes[2 * i + 1] as char).to_digit(16)?;
        out[i] = ((hi << 4) | lo) as u8;
    }
    Some(out)
}

/// The override store. One process-global instance backs the public
/// accessors; tests use their own instances.
#[derive(Default)]
pub struct HgStore {
    cfg: RwLock<HgConfig>,
}

impl HgStore {
    pub fn new() -> Self {
        HgStore {
            cfg: RwLock::new(HgConfig::default()),
        }
    }

    /// Applies one pushed bundle: protocol fields are sanitised, routes
    /// are re-validated and merged with the built-ins. A bundle replaces
    /// the previous one wholesale (the app layer always pushes its full
    /// effective config). Returns a small JSON summary of what is now in
    /// effect.
    pub fn apply(&self, cfg: HgConfig) -> String {
        let clean = HgConfig {
            routes: merge_routes(&cfg.routes),
            protocol: sanitize_protocol(cfg.protocol),
        };
        let summary = serde_json::json!({
            "routes": clean.routes.len(),
            "field21": clean.protocol.field21,
            "flags": clean.protocol.flags_hex.is_some(),
            "versionCode": clean.protocol.version_code,
        });
        if let Ok(mut slot) = self.cfg.write() {
            *slot = clean;
        }
        summary.to_string()
    }

    /// Parses and applies a pushed JSON bundle.
    pub fn apply_json(&self, body: &str) -> Result<String, String> {
        let cfg: HgConfig =
            serde_json::from_str(body).map_err(|e| format!("hongguo upstream config: {e}"))?;
        Ok(self.apply(cfg))
    }

    /// The current override bundle as JSON (`{}`-ish when never applied).
    pub fn snapshot_json(&self) -> String {
        match self.cfg.read() {
            Ok(cfg) => serde_json::to_string(&*cfg).unwrap_or_else(|_| "{}".to_string()),
            Err(_) => "{}".to_string(),
        }
    }

    pub fn field21(&self, fallback: i64) -> i64 {
        match self.cfg.read() {
            Ok(cfg) => cfg.protocol.field21.unwrap_or(fallback),
            Err(_) => fallback,
        }
    }

    pub fn flags(&self, fallback: [u8; 8]) -> [u8; 8] {
        match self.cfg.read() {
            Ok(cfg) => cfg
                .protocol
                .flags_hex
                .as_deref()
                .and_then(parse_flags_hex)
                .unwrap_or(fallback),
            Err(_) => fallback,
        }
    }

    pub fn profile(&self, key: &str, fallback: &str) -> String {
        let value = match self.cfg.read() {
            Ok(cfg) => match key {
                "version_code" => cfg.protocol.version_code.clone(),
                "version_name" => cfg.protocol.version_name.clone(),
                "channel" => cfg.protocol.channel.clone(),
                "device_type" => cfg.protocol.device_type.clone(),
                "device_brand" => cfg.protocol.device_brand.clone(),
                "os_version" => cfg.protocol.os_version.clone(),
                "os_api" => cfg.protocol.os_api.clone(),
                _ => None,
            },
            Err(_) => None,
        };
        value.unwrap_or_else(|| fallback.to_string())
    }

    /// Host for a route slot ("a" / "b"). Before any bundle is applied the
    /// caller's compiled fallback is returned untouched; afterwards the
    /// merged table answers (synced entry for the slot first, built-ins
    /// always present in the table).
    pub fn route_host(&self, slot: &str, fallback: &str) -> String {
        let routes = match self.cfg.read() {
            Ok(cfg) => cfg.routes.clone(),
            Err(_) => Vec::new(),
        };
        resolve_in_table(&routes, slot).unwrap_or_else(|| fallback.to_string())
    }

    /// The host a synced bundle assigns to a slot, when it differs from
    /// the built-in line for that slot. `None` when nothing was ever
    /// applied, or when the synced answer *is* the built-in host (no
    /// distinct foreign line exists for the slot).
    pub fn synced_host(&self, slot: &str) -> Option<String> {
        let routes = match self.cfg.read() {
            Ok(cfg) => cfg.routes.clone(),
            Err(_) => Vec::new(),
        };
        let resolved = resolve_in_table(&routes, slot)?;
        let builtin = builtin_routes()
            .into_iter()
            .find(|r| r.id == slot)
            .map(|r| r.host);
        match builtin {
            Some(b) if b == resolved => None,
            _ => Some(resolved),
        }
    }

    /// Ordered host candidates for a slot: the synced line first (it is
    /// the designated primary), then this shell's own compiled line, so
    /// the built-in line always keeps an explicit fallback position and
    /// stays reachable when the synced host is down. Without a distinct
    /// synced host the list is exactly the compiled line.
    pub fn route_hosts(&self, slot: &str, compiled: &str) -> Vec<String> {
        match self.synced_host(slot) {
            Some(host) if host != compiled => vec![host, compiled.to_string()],
            _ => vec![compiled.to_string()],
        }
    }
}

/// Resolves a slot against one merged route table: the entry carrying
/// the slot id wins; slot "a" otherwise takes the first entry; slot "b"
/// otherwise prefers a second distinct host and shares the first when
/// there is none. `None` only for an empty table.
fn resolve_in_table(routes: &[HgRoute], slot: &str) -> Option<String> {
    if routes.is_empty() {
        return None;
    }
    if let Some(route) = routes.iter().find(|r| r.id == slot) {
        return Some(route.host.clone());
    }
    if slot == "a" {
        return Some(routes[0].host.clone());
    }
    let first = &routes[0].host;
    Some(
        routes
            .iter()
            .map(|r| &r.host)
            .find(|h| *h != first)
            .cloned()
            .unwrap_or_else(|| first.clone()),
    )
}

fn store() -> &'static HgStore {
    static STORE: OnceLock<HgStore> = OnceLock::new();
    STORE.get_or_init(HgStore::new)
}

/// Pushes one validated-by-caller bundle into the global store. The store
/// re-validates regardless; see [`HgStore::apply_json`].
pub fn apply_json(body: &str) -> Result<String, String> {
    store().apply_json(body)
}

/// Current global override bundle as JSON.
pub fn snapshot_json() -> String {
    store().snapshot_json()
}

/// Effective envelope field 21: override when synced, else `fallback`.
pub fn field21(fallback: i64) -> i64 {
    store().field21(fallback)
}

/// Effective envelope flags word: override when synced, else `fallback`.
pub fn flags(fallback: [u8; 8]) -> [u8; 8] {
    store().flags(fallback)
}

/// Effective device-profile field (`version_code`, `version_name`,
/// `channel`, `device_type`, `device_brand`, `os_version`, `os_api`).
pub fn profile(key: &str, fallback: &str) -> String {
    store().profile(key, fallback)
}

/// Effective host for a route slot ("a" / "b").
pub fn route_host(slot: &str, fallback: &str) -> String {
    store().route_host(slot, fallback)
}

/// The distinct synced host for a slot, if a bundle re-pointed it away
/// from the built-in line.
pub fn synced_host(slot: &str) -> Option<String> {
    store().synced_host(slot)
}

/// Ordered host candidates for a slot (synced line first, this shell's
/// own compiled line as the explicit fallback).
pub fn route_hosts(slot: &str, compiled: &str) -> Vec<String> {
    store().route_hosts(slot, compiled)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn field21_whitelist() {
        assert!(valid_field21(369));
        assert!(valid_field21(200));
        assert!(valid_field21(500));
        assert!(!valid_field21(312)); // proven stale upstream
        assert!(!valid_field21(199));
        assert!(!valid_field21(501));
    }

    #[test]
    fn flags_whitelist() {
        assert!(valid_flags_hex("0000000000000000"));
        assert!(valid_flags_hex("0123456789abcdef"));
        assert!(!valid_flags_hex("4480000000000000")); // proven stale upstream
        assert!(!valid_flags_hex("44800000000000000"));
        assert!(!valid_flags_hex("zz00000000000000"));
    }

    #[test]
    fn version_whitelist() {
        assert!(valid_version_code("74732"));
        assert!(!valid_version_code("71332")); // below the 7.4 generation floor
        assert!(!valid_version_code("7433"));
        assert!(valid_version_name("7.4.7.32"));
        assert!(valid_version_name("7.5.0.1"));
        assert!(!valid_version_name("7.1.3.32")); // old series must not override
        assert!(!valid_version_name("8.0.0.1"));
        assert!(!valid_version_name("7.4.7"));
    }

    #[test]
    fn sanitize_drops_only_bad_fields() {
        let p = sanitize_protocol(HgProtocol {
            field21: Some(312),
            flags_hex: Some("0123456789ABCDEF".to_string()),
            version_code: Some("71332".to_string()),
            version_name: Some("7.4.7.32".to_string()),
            channel: Some("update_64".to_string()),
            device_type: Some("bad type!".to_string()),
            device_brand: Some("Redmi".to_string()),
            os_version: Some("16".to_string()),
            os_api: Some("360".to_string()),
        });
        assert_eq!(p.field21, None);
        assert_eq!(p.flags_hex.as_deref(), Some("0123456789abcdef"));
        assert_eq!(p.version_code, None);
        assert_eq!(p.version_name.as_deref(), Some("7.4.7.32"));
        assert_eq!(p.channel.as_deref(), Some("update_64"));
        assert_eq!(p.device_type, None);
        assert_eq!(p.device_brand.as_deref(), Some("Redmi"));
        assert_eq!(p.os_version.as_deref(), Some("16"));
        assert_eq!(p.os_api, None);
    }

    #[test]
    fn route_validation_and_merge_keeps_builtins() {
        assert!(validate_route(
            "",
            "api5-normal-sinfonlinea.fqnovel.com",
            "/reading/bookapi/video_tab/video_model/v1/"
        )
        .is_some());
        assert!(validate_route(
            "",
            "evil.example.com",
            "/reading/bookapi/video_tab/video_model/v1/"
        )
        .is_none());
        assert!(validate_route(
            "",
            "api5-normal-sinfonlinea.fqnovel.com",
            "/novel/player/video_detail/v1/"
        )
        .is_none());
        let merged = merge_routes(&[HgRoute {
            id: "a".to_string(),
            host: "api9-normal-sinfonlinea.fqnovel.com".to_string(),
            path: "/reading/bookapi/video_tab/video_model/v1/".to_string(),
        }]);
        // Synced slot a wins for slot a; built-in b is still there.
        assert_eq!(merged[0].host, "api9-normal-sinfonlinea.fqnovel.com");
        assert!(merged
            .iter()
            .any(|r| r.id == "b" && r.host.ends_with("sinfonlineb.fqnovel.com")));
        assert!(merged.len() <= 8);
    }

    #[test]
    fn store_baseline_and_override() {
        let s = HgStore::new();
        // Never applied: every accessor returns the caller's baseline.
        assert_eq!(s.field21(377), 377);
        assert_eq!(s.flags([9u8; 8]), [9u8; 8]);
        assert_eq!(s.profile("version_code", "74332"), "74332");
        assert_eq!(
            s.route_host("b", "api5-normal-sinfonlineb.fqnovel.com"),
            "api5-normal-sinfonlineb.fqnovel.com"
        );

        let summary = s
            .apply_json(
                r#"{"routes":[{"id":"a","host":"api9-normal-sinfonlinea.fqnovel.com","path":"/reading/bookapi/video_tab/video_model/v1/"}],
                    "protocol":{"field21":369,"flagsHex":"0000000000000000","versionCode":"74732","channel":"update_64"}}"#,
            )
            .expect("apply");
        assert!(summary.contains("\"routes\":3")); // synced a + built-in a + built-in b
        assert_eq!(s.field21(377), 369);
        assert_eq!(s.flags([9u8; 8]), [0u8; 8]);
        assert_eq!(s.profile("version_code", "74332"), "74732");
        assert_eq!(s.profile("device_type", "PGT-AN10"), "PGT-AN10"); // absent field keeps baseline
        assert_eq!(
            s.route_host("a", "x"),
            "api9-normal-sinfonlinea.fqnovel.com"
        );
        assert_eq!(
            s.route_host("b", "x"),
            "api5-normal-sinfonlineb.fqnovel.com"
        );

        // A stale bundle is rejected field by field, never applied.
        let s2 = HgStore::new();
        s2.apply_json(r#"{"protocol":{"field21":312,"flagsHex":"4480000000000000"}}"#)
            .expect("apply stale");
        assert_eq!(s2.field21(377), 377);
        assert_eq!(s2.flags([9u8; 8]), [9u8; 8]);
    }

    #[test]
    fn own_line_keeps_a_fallback_slot_behind_the_synced_line() {
        let s = HgStore::new();
        // Never applied: no synced line; candidates are the compiled line.
        assert_eq!(s.synced_host("a"), None);
        assert_eq!(
            s.route_hosts("a", "api5-normal-sinfonlinea.fqnovel.com"),
            vec!["api5-normal-sinfonlinea.fqnovel.com".to_string()]
        );

        // A bundle re-points slot a: the synced line leads, and this
        // shell's own compiled line stays as the second candidate.
        s.apply_json(
            r#"{"routes":[{"id":"a","host":"api9-normal-sinfonlinea.fqnovel.com","path":"/reading/bookapi/video_tab/video_model/v1/"}]}"#,
        )
        .expect("apply");
        assert_eq!(
            s.synced_host("a").as_deref(),
            Some("api9-normal-sinfonlinea.fqnovel.com")
        );
        assert_eq!(
            s.route_hosts("a", "api5-normal-sinfonlinea.fqnovel.com"),
            vec![
                "api9-normal-sinfonlinea.fqnovel.com".to_string(),
                "api5-normal-sinfonlinea.fqnovel.com".to_string(),
            ]
        );
        // Slot b has no synced entry of its own in that bundle: the merged
        // table answers with the built-in b, which *is* our line, so there
        // is no distinct synced host and no extra candidate.
        assert_eq!(s.synced_host("b"), None);
        assert_eq!(
            s.route_hosts("b", "api5-normal-sinfonlineb.fqnovel.com"),
            vec!["api5-normal-sinfonlineb.fqnovel.com".to_string()]
        );

        // A bundle naming the built-in hosts adds no foreign line at all.
        let s2 = HgStore::new();
        s2.apply_json(
            r#"{"routes":[{"id":"a","host":"api5-normal-sinfonlinea.fqnovel.com","path":"/reading/bookapi/video_tab/video_model/v1/"},{"id":"b","host":"api5-normal-sinfonlineb.fqnovel.com","path":"/reading/bookapi/video_tab/video_model/v1/"}]}"#,
        )
        .expect("apply builtin-named");
        assert_eq!(s2.synced_host("a"), None);
        assert_eq!(s2.synced_host("b"), None);

        // An entry whose id matches no slot takes no part in slot
        // resolution (the same rule route_host has always applied):
        // the merged table still carries the built-in a entry, slot a
        // resolves to it, and there is no distinct synced line.
        let s3 = HgStore::new();
        s3.apply_json(
            r#"{"routes":[{"id":"upstream","host":"api7-normal-sinfonlinec.fqnovel.com","path":"/reading/bookapi/video_tab/video_model/v1/"}]}"#,
        )
        .expect("apply upstream-only");
        assert_eq!(s3.synced_host("a"), None);
        assert_eq!(
            s3.route_hosts("a", "api5-normal-sinfonlinea.fqnovel.com"),
            vec!["api5-normal-sinfonlinea.fqnovel.com".to_string()]
        );
    }
}
