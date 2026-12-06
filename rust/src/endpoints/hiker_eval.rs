//! Body route for the core-side Hiker rule engine (`POST
//! /api/v1/hiker/eval`), handled directly from dispatch like the other
//! body routes: the shell POSTs one assembled driver script (shims +
//! injections + preRule + op body, exactly the text the Dart eval port
//! runs on the QJS plugin) and the core executes it in its embedded
//! QuickJS, returning the captured outcome in `HikerEvalOutcome` shape.
//!
//! JS errors are data, not transport failures: the script ran, so the
//! response carries `executed: true` with the JS error text and the
//! shell surfaces it exactly like a Dart-path failure (no silent retry
//! on the other backend — a rule's side effects must not run twice).

use serde_json::json;

use super::Ctx;
use crate::dispatch::{Request, Response};

/// Largest body the eval route accepts. A driver script with its shims
/// is ~100 KiB-class; large `pages` rules reach several hundred KiB.
/// 8 MiB is generous headroom, and both dispatch paths (FFI and
/// loopback) enforce it.
pub const HIKER_EVAL_BODY_LIMIT: usize = 8 * 1024 * 1024;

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
    if req.method != "POST" {
        let mut response = failure(405, "请使用 POST");
        response.headers.push(("allow".into(), "POST".into()));
        return response;
    }
    if req.body.len() > HIKER_EVAL_BODY_LIMIT {
        return failure(400, "海阔规则脚本过长");
    }
    let body = match std::str::from_utf8(&req.body) {
        Ok(body) => body,
        Err(_) => return failure(400, "海阔规则请求无效"),
    };
    let parsed: serde_json::Value = match serde_json::from_str(body) {
        Ok(v) => v,
        Err(_) => return failure(400, "海阔规则请求无效"),
    };
    let get_str = |key: &str| {
        parsed
            .get(key)
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .to_string()
    };
    let script = get_str("script");
    if script.is_empty() {
        return failure(400, "海阔规则脚本为空");
    }
    let tail = get_str("tail");
    let eval_req = crate::hiker_engine::EvalRequest {
        script,
        tail: if tail.is_empty() { None } else { Some(tail) },
        shim_js: get_str("shimJs"),
        files_root: get_str("filesRoot"),
        cache_dir: get_str("cacheDir"),
        proxy_base_url: get_str("proxyBaseUrl"),
        timeout_ms: parsed
            .get("timeoutMs")
            .and_then(|v| v.as_u64())
            .unwrap_or(60_000)
            .clamp(1_000, 300_000),
    };
    let out = tokio::task::spawn_blocking(move || crate::hiker_engine::eval(eval_req)).await;
    match out {
        Ok(Ok(outcome)) => success(json!({
            "success": true,
            "executed": true,
            "kind": outcome.kind,
            "result": outcome.result,
            "value": outcome.value,
            "log": outcome.log,
        })),
        Ok(Err(failure)) => success(json!({
            "success": false,
            "executed": true,
            "error": failure.error,
            "log": failure.log,
        })),
        Err(_) => failure(500, "海阔核心引擎执行失败"),
    }
}
