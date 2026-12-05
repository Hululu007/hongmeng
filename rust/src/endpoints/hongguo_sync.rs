//! Body route for the Hongguo upstream sync bundle (`POST`/`GET
//! /api/v1/hongguo/upstream`), handled directly from dispatch like the
//! account body routes: the app layer pushes its validated routes +
//! protocol constants here, and the core re-validates every value in
//! `crate::hongguo_upstream` before anything takes effect. A `GET`
//! returns the override bundle currently in force (empty when the app
//! has never pushed one, i.e. the build runs purely on compiled-in
//! baselines).

use serde_json::json;

use super::Ctx;
use crate::dispatch::{Request, Response};

/// Largest body the sync route accepts. The bundle is a handful of hosts
/// and constants; 16 KiB is generous headroom, and both dispatch paths
/// (FFI and loopback) enforce it.
pub const HONGGUO_UPSTREAM_BODY_LIMIT: usize = 16 * 1024;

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

pub async fn handle(_ctx: &Ctx, req: &Request) -> Response {
    match req.method.as_str() {
        "GET" => {
            let snapshot = crate::hongguo_upstream::snapshot_json();
            let value: serde_json::Value =
                serde_json::from_str(&snapshot).unwrap_or_else(|_| json!({}));
            success(json!({ "success": true, "config": value }))
        }
        "POST" => {
            if req.body.len() > HONGGUO_UPSTREAM_BODY_LIMIT || !req.query.is_empty() {
                return failure(400, "同步参数无效或过长");
            }
            let body = match std::str::from_utf8(&req.body) {
                Ok(body) => body,
                Err(_) => return failure(400, "同步参数无效"),
            };
            match crate::hongguo_upstream::apply_json(body) {
                Ok(summary) => {
                    let value: serde_json::Value =
                        serde_json::from_str(&summary).unwrap_or_else(|_| json!({}));
                    success(json!({ "success": true, "summary": value }))
                }
                Err(_) => failure(400, "同步参数无效"),
            }
        }
        _ => {
            let mut response = failure(405, "请使用 GET 或 POST");
            response.headers.push(("allow".into(), "GET, POST".into()));
            response
        }
    }
}
