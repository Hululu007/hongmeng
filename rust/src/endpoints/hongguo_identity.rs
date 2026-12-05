//! Body route for the Hongguo playback device identity
//! (`GET`/`POST /api/v1/hongguo/identity`), handled directly from
//! dispatch like the Hongguo upstream sync route.
//!
//! The identity itself lives in `crate::upstream::playback_identity`
//! (process-local anonymous registration for the Hongguo app chain,
//! aid=8662 — deliberately separate from the persistent Fanqie
//! `DevicePool`). This route is the settings surface's only handle on
//! it:
//!
//! - `GET` returns a read-only snapshot (registration state, the device
//!   and install ids, the reset generation, remaining TTL). Reading
//!   never registers: opening the settings page must not mint an
//!   identity.
//! - `POST {"action":"reset"}` performs the user-driven reset
//!   （一键重置）: the core drops the cached device and bumps the
//!   generation; the next playback request registers fresh. Favorites,
//!   history, accounts and the Fanqie pool are outside this state's
//!   reach and are never touched.

use serde_json::json;

use super::Ctx;
use crate::dispatch::{Request, Response};

/// Largest body the identity route accepts. The reset body is a tiny
/// JSON object; 4 KiB is generous headroom, and both dispatch paths
/// (FFI and loopback) enforce it.
pub const HONGGUO_IDENTITY_BODY_LIMIT: usize = 4 * 1024;

fn failure(status: u16, message: &str) -> Response {
    let mut response = Response::json(status, &json!({ "success": false, "error": message }));
    response
        .headers
        .push(("cache-control".into(), "no-store".into()));
    response
}

fn success(payload: serde_json::Value) -> Response {
    let mut response = Response::json(200, &payload);
    response
        .headers
        .push(("cache-control".into(), "no-store".into()));
    response
}

async fn snapshot_payload() -> serde_json::Value {
    match crate::upstream::playback_identity::shared() {
        Ok(identity) => {
            let snapshot = identity.snapshot().await;
            json!({
                "success": true,
                "registered": snapshot.device.is_some(),
                "device_id": snapshot.device.as_ref().map(|d| d.device_id.clone()).unwrap_or_default(),
                "install_id": snapshot.device.as_ref().map(|d| d.install_id.clone()).unwrap_or_default(),
                "cdid": snapshot.device.as_ref().map(|d| d.cdid.clone()).unwrap_or_default(),
                "generation": snapshot.generation,
                "ttl_remaining_secs": snapshot.ttl_remaining_secs,
            })
        }
        Err(error) => json!({ "success": false, "error": error }),
    }
}

pub async fn handle(_ctx: &Ctx, req: &Request) -> Response {
    match req.method.as_str() {
        "GET" => {
            let payload = snapshot_payload().await;
            if payload["success"].as_bool() == Some(true) {
                success(payload)
            } else {
                failure(500, "设备身份暂不可用")
            }
        }
        "POST" => {
            if req.body.len() > HONGGUO_IDENTITY_BODY_LIMIT || !req.query.is_empty() {
                return failure(400, "重置参数无效或过长");
            }
            let body = match std::str::from_utf8(&req.body) {
                Ok(body) => body,
                Err(_) => return failure(400, "重置参数无效"),
            };
            let parsed: serde_json::Value = match serde_json::from_str(body) {
                Ok(value) => value,
                Err(_) => return failure(400, "重置参数无效"),
            };
            if parsed.get("action").and_then(|v| v.as_str()) != Some("reset") {
                return failure(400, "重置参数无效");
            }
            match crate::upstream::playback_identity::shared() {
                Ok(identity) => {
                    let generation = identity.reset().await;
                    success(json!({ "success": true, "generation": generation }))
                }
                Err(_) => failure(500, "设备身份暂不可用"),
            }
        }
        _ => {
            let mut response = failure(405, "请使用 GET 或 POST");
            response.headers.push(("allow".into(), "GET, POST".into()));
            response
        }
    }
}
