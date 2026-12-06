//! Synchronous HTTP for the Hiker core engine's `_http` native:
//! a function-for-function port of tvbox_core's `JsHostApi._http` over
//! `DartSyncHttpClient` (header set semantics, body-over-data priority,
//! the three `postType` encodings, the three buffer modes, the charset
//! decode switch, redirect switch, the 32 MiB body cap, and the
//! never-throws empty-response failure shape). Requests go out through
//! blocking reqwest clients built by the shared egress layer (system
//! proxy + webpki TLS), one per redirect policy, rebuilt when the
//! proxy generation changes.

use std::io::Read as _;
use std::sync::{Mutex, OnceLock};
use std::time::Duration;

use base64::Engine as _;
use rquickjs::function::Rest;
use rquickjs::{Ctx, Function, Value};
use serde_json::{json, Value as Json};

use crate::hiker_engine::{
    js_to_string, json_scalar_to_string, json_to_value, value_to_json, JsonMap, MAX_BODY_BYTES,
};


/// JS entry for `_http`: parses the (url, options) / (options) forms,
/// runs the request synchronously, and either returns the response
/// object or invokes the `complete` callback with it (returning null),
/// exactly like `JsHostApi._http`.
pub(crate) fn http_entry<'js>(
    ctx: &Ctx<'js>,
    args: &Rest<Value<'js>>,
) -> rquickjs::Result<Value<'js>> {
    let first = args.first();
    let (url, options): (String, Json) = match first {
        Some(v) if v.is_object() => {
            let o = value_to_json(v);
            let u = o
                .get("url")
                .map(json_scalar_to_string)
                .unwrap_or_default();
            (u, o)
        }
        _ => {
            let u = first.map(js_to_string).unwrap_or_default();
            let o = args
                .get(1)
                .map(value_to_json)
                .unwrap_or_else(|| json!({}));
            (u, o)
        }
    };
    let complete = match first {
        Some(v) if v.is_object() => v
            .as_object()
            .and_then(|o| o.get::<_, Value<'js>>("complete").ok())
            .filter(|f| f.is_function()),
        _ => args
            .get(1)
            .filter(|v| v.is_object())
            .and_then(|v| v.as_object())
            .and_then(|o| o.get::<_, Value<'js>>("complete").ok())
            .filter(|f| f.is_function()),
    };

    let resp = http_sync(&url, &options);
    let resp_value = json_to_value(ctx, &resp)?;
    if let Some(cb) = complete {
        if let Ok(f) = Function::from_value(cb) {
            let _: Value<'_> = f.call((resp_value,))?;
        }
        return Ok(Value::new_null(ctx.clone()));
    }
    Ok(resp_value)
}

/// Executes one request; never fails — network errors produce the empty
/// response (code 0), mirroring `SyncHttpClient.execute`'s contract.
fn http_sync(url: &str, options: &Json) -> Json {
    let buffer = options
        .get("buffer")
        .and_then(|v| v.as_i64())
        .unwrap_or(0);
    if let Some(resp) = read_local_file(url, buffer) {
        return resp;
    }
    match http_sync_inner(url, options) {
        Some(resp) => resp,
        None => empty_response(buffer),
    }
}

fn empty_response(buffer: i64) -> Json {
    let content = match buffer {
        1 => json!([]),
        _ => json!(""),
    };
    json!({ "code": 0, "headers": {}, "content": content })
}

/// `file://` pseudo-responses, mirroring `JsHostApi._readLocalFile`
/// (404 with empty content when missing; text mode decodes UTF-8
/// leniently, other modes return the raw byte array).
fn read_local_file(url: &str, buffer: i64) -> Option<Json> {
    if !url.starts_with("file://") {
        return None;
    }
    let mut path = url["file://".len()..].to_string();
    if let Some(q) = path.find('?') {
        path.truncate(q);
    }
    if path.contains('%') {
        path = percent_decode(&path);
    }
    if path.len() > 2 && path.starts_with('/') && path.as_bytes()[2] == b':' {
        path = path[1..].to_string();
    }
    let bytes = match std::fs::read(&path) {
        Ok(b) => b,
        Err(_) => {
            return Some(json!({ "code": 404, "headers": {}, "content": "" }));
        }
    };
    let content = if buffer == 0 {
        Json::String(String::from_utf8_lossy(&bytes).into_owned())
    } else {
        Json::Array(bytes.iter().map(|b| json!(*b)).collect())
    };
    Some(json!({ "code": 200, "headers": {}, "content": content }))
}

fn percent_decode(s: &str) -> String {
    let bytes = s.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            let hex = std::str::from_utf8(&bytes[i + 1..i + 3]).unwrap_or("");
            if let Ok(v) = u8::from_str_radix(hex, 16) {
                out.push(v);
                i += 3;
                continue;
            }
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

struct HttpClients {
    follow: Option<reqwest::blocking::Client>,
    no_follow: Option<reqwest::blocking::Client>,
}

fn http_clients() -> Option<&'static HttpClients> {
    static CLIENTS: OnceLock<Mutex<(u64, Option<&'static HttpClients>)>> = OnceLock::new();
    let cache = CLIENTS.get_or_init(|| Mutex::new((u64::MAX, None)));
    let gen = crate::egress_proxy::generation();
    {
        let guard = cache.lock().ok()?;
        if guard.0 == gen {
            if let Some(c) = guard.1 {
                return Some(c);
            }
        }
    }
    let build = |follow: bool| {
        let b = reqwest::blocking::Client::builder()
            .connect_timeout(Duration::from_millis(5000))
            .redirect(if follow {
                reqwest::redirect::Policy::limited(10)
            } else {
                reqwest::redirect::Policy::none()
            });
        let b = crate::egress_proxy::apply_to_blocking_builder(b);
        b.build().ok()
    };
    let built: &'static HttpClients = Box::leak(Box::new(HttpClients {
        follow: build(true),
        no_follow: build(false),
    }));
    let mut guard = cache.lock().ok()?;
    *guard = (gen, Some(built));
    Some(built)
}

fn http_sync_inner(url: &str, options: &Json) -> Option<Json> {
    let method_raw = options
        .get("method")
        .map(json_scalar_to_string)
        .unwrap_or_else(|| "get".to_string());
    let method = match method_raw.to_lowercase().as_str() {
        "header" => reqwest::Method::HEAD,
        "get" => reqwest::Method::GET,
        "post" => reqwest::Method::POST,
        _ => reqwest::Method::from_bytes(method_raw.to_uppercase().as_bytes()).ok()?,
    };
    let buffer = options.get("buffer").and_then(|v| v.as_i64()).unwrap_or(0);
    let timeout_ms = options
        .get("timeout")
        .and_then(|v| v.as_i64())
        .unwrap_or(10_000)
        .max(0) as u64;
    let follow = options
        .get("redirect")
        .and_then(|v| v.as_i64())
        .unwrap_or(1)
        == 1;

    let clients = http_clients()?;
    let client = if follow { clients.follow.as_ref() } else { clients.no_follow.as_ref() }?;

    let mut req = client.request(method.clone(), url);
    // Headers: set semantics (one value per name), like dart:io's
    // `headers.set`.
    let mut has_content_type = false;
    if let Some(Json::Object(headers)) = options.get("headers") {
        for (k, v) in headers {
            if k.eq_ignore_ascii_case("content-type") {
                has_content_type = true;
            }
            req = req.header(k.as_str(), json_scalar_to_string(v));
        }
    }

    // Body: explicit `body` wins over `data` (original Req semantics).
    let body_str = options.get("body").and_then(|v| v.as_str());
    let data = options.get("data");
    let mut body_bytes: Option<Vec<u8>> = None;
    let mut implied_ct: Option<&str> = None;
    if let Some(body) = body_str {
        body_bytes = Some(body.as_bytes().to_vec());
    } else if let Some(Json::Object(map)) = data.filter(|d| !d.is_null()) {
        if !map.is_empty() {
            let post_type = options
                .get("postType")
                .map(json_scalar_to_string)
                .unwrap_or_else(|| "json".to_string());
            match post_type.as_str() {
                "form" => {
                    let qs = map
                        .iter()
                        .map(|(k, v)| {
                            format!(
                                "{}={}",
                                url_query_encode(k),
                                url_query_encode(&json_scalar_to_string(v))
                            )
                        })
                        .collect::<Vec<_>>()
                        .join("&");
                    body_bytes = Some(qs.into_bytes());
                    implied_ct = Some("application/x-www-form-urlencoded");
                }
                "form-data" => {
                    let boundary = format!(
                        "----tvbox-boundary-{}",
                        std::time::SystemTime::now()
                            .duration_since(std::time::UNIX_EPOCH)
                            .map(|d| d.as_micros())
                            .unwrap_or(0)
                    );
                    let mut sb = String::new();
                    for (k, v) in map {
                        sb.push_str(&format!(
                            "--{boundary}\r\nContent-Disposition: form-data; name=\"{k}\"\r\n\r\n{}\r\n",
                            json_scalar_to_string(v)
                        ));
                    }
                    sb.push_str(&format!("--{boundary}--\r\n"));
                    body_bytes = Some(sb.into_bytes());
                    implied_ct = Some("multipart/form-data");
                    req = req.header(
                        "content-type",
                        format!("multipart/form-data; boundary={boundary}"),
                    );
                    has_content_type = true;
                }
                _ => {
                    body_bytes = Some(Json::Object(map.clone()).to_string().into_bytes());
                    implied_ct = Some("application/json");
                }
            }
        }
    } else if let Some(Json::String(s)) = data {
        if !s.is_empty() {
            body_bytes = Some(s.as_bytes().to_vec());
        }
    }
    if let Some(bytes) = body_bytes {
        if method != reqwest::Method::HEAD {
            if !has_content_type {
                if let Some(ct) = implied_ct {
                    req = req.header("content-type", ct);
                }
            }
            req = req.body(bytes);
        }
    }
    if timeout_ms > 0 {
        req = req.timeout(Duration::from_millis(timeout_ms));
    }

    let mut resp = req.send().ok()?;
    let status = resp.status().as_u16();
    // Header map: name -> string for a single value, array for several
    // (JsHostApi._toJsResponse shape).
    let mut headers = JsonMap::new();
    let mut grouped: Vec<(String, Vec<String>)> = Vec::new();
    for (name, value) in resp.headers().iter() {
        let v = String::from_utf8_lossy(value.as_bytes()).into_owned();
        match grouped.iter_mut().find(|(n, _)| *n == name.as_str()) {
            Some((_, vs)) => vs.push(v),
            None => grouped.push((name.as_str().to_string(), vec![v])),
        }
    }
    for (name, values) in grouped {
        if values.len() == 1 {
            headers.insert(name, Json::String(values.into_iter().next().unwrap()));
        } else {
            headers.insert(
                name,
                Json::Array(values.into_iter().map(Json::String).collect()),
            );
        }
    }
    let mut bytes = Vec::new();
    // Read at most cap+1 bytes; an over-cap body is dropped but status
    // and headers are kept (DartSyncHttpClient behaviour).
    let over = {
        let mut limited = resp.by_ref().take((MAX_BODY_BYTES + 1) as u64);
        limited.read_to_end(&mut bytes).ok()?;
        bytes.len() > MAX_BODY_BYTES
    };
    if over {
        bytes.clear();
    }
    let content = match buffer {
        1 => Json::Array(bytes.iter().map(|b| json!(*b)).collect()),
        2 => Json::String(base64::engine::general_purpose::STANDARD.encode(&bytes)),
        _ => Json::String(decode_text(&bytes, &headers)),
    };
    Some(json!({ "code": status, "headers": headers, "content": content }))
}

/// Text decoding per `DartSyncHttpClient._decodeText`: charset from the
/// Content-Type header (no explicit charset ever reaches this layer from
/// the JS options), GBK family via encoding_rs' GB18030, latin1 byte
/// preserving, everything else UTF-8 lossy.
pub(crate) fn decode_text(bytes: &[u8], headers: &JsonMap) -> String {
    let content_type = headers
        .iter()
        .find(|(k, _)| k.eq_ignore_ascii_case("content-type"))
        .map(|(_, v)| json_scalar_to_string(v))
        .unwrap_or_default();
    let mut charset = "utf-8".to_string();
    for part in content_type.split(';') {
        let p = part.trim().to_lowercase();
        if let Some(rest) = p.strip_prefix("charset=") {
            charset = rest.replace('"', "").trim().to_string();
        }
    }
    match charset.as_str() {
        "gbk" | "gb2312" | "gb18030" => {
            encoding_rs::GB18030.decode(bytes).0.into_owned()
        }
        "latin1" | "iso-8859-1" => bytes.iter().map(|b| *b as char).collect(),
        // Any other label falls back to UTF-8 lossy, exactly like the
        // Dart switch (it does not special-case big5 either).
        _ => String::from_utf8_lossy(bytes).into_owned(),
    }
}

/// Uri.encodeQueryComponent equivalent for form bodies.
pub(crate) fn url_query_encode(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for b in s.bytes() {
        match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => {
                out.push(b as char)
            }
            b' ' => out.push('+'),
            _ => out.push_str(&format!("%{b:02X}")),
        }
    }
    out
}

