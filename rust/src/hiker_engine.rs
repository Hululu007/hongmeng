//! Core-side Hiker rule engine: an embedded QuickJS (rquickjs /
//! QuickJS-ng) that executes Hiker rule driver scripts inside fqapi_core,
//! with the host API implemented natively in Rust.
//!
//! This mirrors the Dart eval port (`hiker_eval.dart` + tvbox_core's
//! `JsHostApi` + `DartSyncHttpClient`) function for function, so the shell
//! can run the *same* assembled driver script (shims -> injections ->
//! preRule -> op body) on either backend and get the same outcome:
//!
//! - one fresh JS runtime per eval, 64 MiB memory limit, job pump with a
//!   10 s ceiling, optional lazy-rule tail evaluation after the pump;
//! - natives `_http`, `cancelByTag`, `getProxy`, `js2Proxy`, `local`,
//!   `__hikerCapture`, the six `__hiker*File*` bridge functions and the
//!   console sink;
//! - the `local` KV store uses the exact on-disk format of the Dart
//!   worker's store (`<cacheDir>/local_store.json`, flat `id|key` map),
//!   so both backends share rule storage when the shell falls back.
//!
//! Everything above the natives (selector engine, crypto, the Hiker
//! prelude) stays JavaScript text assembled by the Dart runtime; only the
//! execution moves into the core.

use std::cell::RefCell;
use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::rc::Rc;
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, Instant};

use base64::Engine as _;
use rquickjs::function::Rest;
use rquickjs::{Context, Ctx, Function, Object, Runtime, Value};
use serde_json::{json, Value as Json};

/// serde_json 1.0.154's `Map` is generic with no defaults; pin the
/// concrete object map type used across the engine.
pub(crate) type JsonMap = serde_json::Map<String, Json>;

/// Site key the host API is installed under (same as the Dart worker).
const HIKER_SITE_KEY: &str = "__hiker__";

/// Response body cap, mirroring `DartSyncHttpClient._maxBodyBytes`.
pub(crate) const MAX_BODY_BYTES: usize = 32 << 20;

/// One eval request, as decoded by the endpoint handler.
#[derive(Debug, Clone)]
pub struct EvalRequest {
    /// Assembled driver script (shims + injections + preRule + op body).
    pub script: String,
    /// Optional lazy-rule tail expression, evaluated after the job pump.
    pub tail: Option<String>,
    /// `kIdjNativeShimJs` text supplied by the shell (single source of
    /// truth stays in Dart; evaluated before the driver script).
    pub shim_js: String,
    /// Root the file bridge is clamped to (`<appSupport>/hiker_files`).
    pub files_root: String,
    /// Directory holding `local_store.json` (shared with the Dart path).
    pub cache_dir: String,
    /// Gateway proxy base URL handed to `getProxy`/`js2Proxy`
    /// (empty for Hiker today, exactly as the Dart worker passes it).
    pub proxy_base_url: String,
    /// Wall-clock budget for the whole eval; also the JS interrupt line.
    pub timeout_ms: u64,
}

/// A completed eval (mirrors Dart's `HikerEvalOutcome` plus the log).
#[derive(Debug, Clone, Default)]
pub struct EvalOutcome {
    pub kind: Option<String>,
    pub result: Option<String>,
    pub value: Option<String>,
    pub log: String,
}

/// The eval ran but the script threw; carries the JS error text and log.
#[derive(Debug)]
pub struct EvalFailure {
    pub error: String,
    pub log: String,
}

/// Serialises evals core-wide: the Dart port serialises through its
/// runner chain, and the shared KV file assumes a single writer.
fn eval_lock() -> &'static Mutex<()> {
    static LOCK: OnceLock<Mutex<()>> = OnceLock::new();
    LOCK.get_or_init(|| Mutex::new(()))
}

/// Runs one eval on a dedicated 64 MiB-stack thread (the Dart worker's
/// engine is configured with a 64 MiB stack; a pooled blocking thread's
/// default stack would let deep rule recursion hit the native limit
/// before QuickJS's own accounting does).
pub fn eval(req: EvalRequest) -> Result<EvalOutcome, EvalFailure> {
    let _guard = eval_lock().lock().unwrap_or_else(|p| p.into_inner());
    let timeout_ms = req.timeout_ms;
    let (tx, rx) = std::sync::mpsc::channel();
    let spawned = std::thread::Builder::new()
        .name("hiker-core-eval".to_string())
        .stack_size(64 * 1024 * 1024)
        .spawn(move || {
            let out = eval_inner(&req);
            let _ = tx.send(out);
        });
    match spawned {
        Ok(_handle) => {
            // The interrupt handler bounds JS execution; the extra slack
            // covers engine setup and native HTTP tails.
            let budget = Duration::from_millis(timeout_ms.saturating_add(15_000));
            match rx.recv_timeout(budget) {
                Ok(out) => out,
                Err(_) => Err(EvalFailure {
                    error: format!(
                        "海阔规则执行超时（{}s），已重置引擎",
                        timeout_ms / 1000
                    ),
                    log: String::new(),
                }),
            }
        }
        Err(e) => Err(EvalFailure {
            error: format!("海阔核心引擎启动失败：{e}"),
            log: String::new(),
        }),
    }
}

struct Shared {
    capture_kind: Option<String>,
    capture_payload: Option<String>,
    log: String,
    kv: KvStore,
    files_root: PathBuf,
    proxy_base_url: String,
    cancelled_tags: Vec<Json>,
}

type SharedRc = Rc<RefCell<Shared>>;

fn eval_inner(req: &EvalRequest) -> Result<EvalOutcome, EvalFailure> {
    let shared: SharedRc = Rc::new(RefCell::new(Shared {
        capture_kind: None,
        capture_payload: None,
        log: String::new(),
        kv: KvStore::load(&req.cache_dir),
        files_root: PathBuf::from(&req.files_root),
        proxy_base_url: req.proxy_base_url.clone(),
        cancelled_tags: Vec::new(),
    }));

    let runtime = match Runtime::new() {
        Ok(rt) => rt,
        Err(e) => {
            return Err(EvalFailure {
                error: format!("海阔核心引擎创建失败：{e}"),
                log: String::new(),
            })
        }
    };
    runtime.set_memory_limit(64 * 1024 * 1024);
    runtime.set_max_stack_size(64 * 1024 * 1024);
    let deadline = Instant::now() + Duration::from_millis(req.timeout_ms.max(1));
    runtime.set_interrupt_handler(Some(Box::new(move || Instant::now() >= deadline)));

    let context = match Context::full(&runtime) {
        Ok(c) => c,
        Err(e) => {
            return Err(EvalFailure {
                error: format!("海阔核心引擎创建失败：{e}"),
                log: String::new(),
            })
        }
    };

    let run = context.with(|ctx| -> Result<EvalOutcome, EvalFailure> {
        install_natives(&ctx, &shared).map_err(|e| EvalFailure {
            error: format!("海阔核心引擎装配失败：{e}"),
            log: String::new(),
        })?;
        eval_js(&ctx, HTTP_SHIM_JS, &shared)?;
        if !req.shim_js.is_empty() {
            eval_js(&ctx, &req.shim_js, &shared)?;
        }
        eval_js(&ctx, &req.script, &shared)?;
        pump_jobs(&ctx, &shared);
        let mut tail_value = None;
        if let Some(tail) = req.tail.as_deref().filter(|t| !t.is_empty()) {
            let v = eval_js_value(&ctx, tail, &shared)?;
            pump_jobs(&ctx, &shared);
            tail_value = Some(js_to_string(&v));
        }
        let s = shared.borrow();
        Ok(EvalOutcome {
            kind: s.capture_kind.clone(),
            result: s.capture_payload.clone(),
            value: tail_value,
            log: s.log.clone(),
        })
    });
    match run {
        Ok(out) => Ok(out),
        Err(f) => Err(f),
    }
}

/// Evaluates a script, discarding its completion value; a throw becomes
/// an [EvalFailure] with the JS error text (the Dart port surfaces the
/// QuickJS exception the same way).
fn eval_js(ctx: &Ctx<'_>, source: &str, shared: &SharedRc) -> Result<(), EvalFailure> {
    match ctx.eval::<Value<'_>, _>(source) {
        Ok(_) => Ok(()),
        Err(_) => Err(EvalFailure {
            error: exception_text(ctx),
            log: shared.borrow().log.clone(),
        }),
    }
}

fn eval_js_value<'js>(
    ctx: &Ctx<'js>,
    source: &str,
    shared: &SharedRc,
) -> Result<Value<'js>, EvalFailure> {
    match ctx.eval::<Value<'js>, _>(source) {
        Ok(v) => Ok(v),
        Err(_) => Err(EvalFailure {
            error: exception_text(ctx),
            log: shared.borrow().log.clone(),
        }),
    }
}

/// Reads the pending exception after a failed eval, mirroring how the
/// Dart bridge stringifies a QuickJS error (`error` + message).
fn exception_text(ctx: &Ctx<'_>) -> String {
    let exc = ctx.catch();
    exception_value_text(&exc)
}

/// Formats an exception value the way the Dart bridge stringifies a
/// QuickJS error (`name: message`, bare message for plain `Error`).
fn exception_value_text(exc: &Value<'_>) -> String {
    if let Some(e) = exc.as_exception() {
        let msg = e.message().unwrap_or_default();
        let name = e
            .get::<_, Option<String>>("name")
            .ok()
            .flatten()
            .unwrap_or_default();
        if msg.is_empty() {
            return name;
        }
        if name.is_empty() || name == "Error" {
            return msg;
        }
        return format!("{name}: {msg}");
    }
    js_to_string(exc)
}

/// Drains the QuickJS job queue. rquickjs' `drain_jobs` runs the queue
/// to empty (the Dart worker's pump is likewise run-to-empty under its
/// 10 s / 100k guards; the engine interrupt handler bounds total time).
/// A job that throws is recorded in the eval log, mirroring the Dart
/// worker surfacing job exceptions on its log channel rather than
/// failing the whole eval.
fn pump_jobs(ctx: &Ctx<'_>, shared: &SharedRc) {
    if let Err(job_err) = ctx.drain_jobs() {
        if let Ok(v) = job_err.into_value(ctx) {
            let text = exception_value_text(&v);
            let mut s = shared.borrow_mut();
            s.log.push_str("[job] ");
            s.log.push_str(&text);
            s.log.push('\n');
        }
    }
}

/// JS `String(value)` for the shapes the tail channel can produce.
pub(crate) fn js_to_string(v: &Value<'_>) -> String {
    if v.is_undefined() || v.is_null() {
        return String::new();
    }
    if let Some(s) = v.as_string() {
        return s.to_string().unwrap_or_default();
    }
    if let Some(b) = v.as_bool() {
        return b.to_string();
    }
    if let Some(n) = v.as_int() {
        return n.to_string();
    }
    if let Some(n) = v.as_float() {
        return n.to_string();
    }
    // Objects/arrays: JSON, like Dart's `v?.toString()` fallback for the
    // tail channel (the runtime wraps tails to return strings anyway).
    value_to_json(v).to_string()
}

/// Converts a JS value into a JSON value (for `_http` arguments and for
/// returning byte arrays / nested option objects).
pub(crate) fn value_to_json(v: &Value<'_>) -> Json {
    if v.is_undefined() || v.is_null() {
        return Json::Null;
    }
    if let Some(b) = v.as_bool() {
        return Json::Bool(b);
    }
    if let Some(n) = v.as_int() {
        return json!(n);
    }
    if let Some(n) = v.as_float() {
        return serde_json::Number::from_f64(n).map(Json::Number).unwrap_or(Json::Null);
    }
    if let Some(s) = v.as_string() {
        return Json::String(s.to_string().unwrap_or_default());
    }
    if let Some(arr) = v.as_array() {
        let mut out = Vec::with_capacity(arr.len());
        for i in 0..arr.len() {
            out.push(arr.get::<Value<'_>>(i).map(|e| value_to_json(&e)).unwrap_or(Json::Null));
        }
        return Json::Array(out);
    }
    if let Some(obj) = v.as_object() {
        let mut map = JsonMap::new();
        for k in obj.keys::<String>().flatten() {
            let val = obj.get::<String, Value<'_>>(k.clone()).map(|e| value_to_json(&e)).unwrap_or(Json::Null);
            map.insert(k, val);
        }
        return Json::Object(map);
    }
    Json::Null
}

/// Builds a JS value from a JSON value (for `_http` responses).
pub(crate) fn json_to_value<'js>(ctx: &Ctx<'js>, v: &Json) -> rquickjs::Result<Value<'js>> {
    Ok(match v {
        Json::Null => Value::new_null(ctx.clone()),
        Json::Bool(b) => Value::new_bool(ctx.clone(), *b),
        Json::Number(n) => {
            if let Some(i) = n.as_i64().filter(|i| i32::try_from(*i).is_ok()) {
                Value::new_int(ctx.clone(), i as i32)
            } else if let Some(u) = n.as_u64() {
                Value::new_float(ctx.clone(), u as f64)
            } else {
                Value::new_float(ctx.clone(), n.as_f64().unwrap_or(0.0))
            }
        }
        Json::String(s) => rquickjs::String::from_str(ctx.clone(), s)?.into_value(),
        Json::Array(items) => {
            let arr = rquickjs::Array::new(ctx.clone())?;
            for (i, item) in items.iter().enumerate() {
                arr.set(i, json_to_value(ctx, item)?)?;
            }
            arr.into_value()
        }
        Json::Object(map) => {
            let obj = Object::new(ctx.clone())?;
            for (k, item) in map {
                obj.set(k.as_str(), json_to_value(ctx, item)?)?;
            }
            obj.into_value()
        }
    })
}

// ---------------------------------------------------------------------------
// Native installation
// ---------------------------------------------------------------------------

/// `_http` native body. A named generic function (not a closure) so the
/// `'js` lifetime unifies across ctx/args/return — a closure's elided
/// lifetimes do not unify and the borrow escapes.
fn http_native<'js>(
    ctx: Ctx<'js>,
    args: Rest<Value<'js>>,
) -> rquickjs::Result<Value<'js>> {
    crate::hiker_http::http_entry(&ctx, &args)
}

fn install_natives(ctx: &Ctx<'_>, shared: &SharedRc) -> rquickjs::Result<()> {
    let globals = ctx.globals();

    // Console sink: QuickJS ships without `console`; the Dart bridge
    // provides one wired to its log sink, so the core does the same.
    {
        let s = shared.clone();
        globals.set(
            "__hkLog",
            Function::new(ctx.clone(), move |args: Rest<Value<'_>>| {
                let parts: Vec<String> = args.iter().map(js_to_string).collect();
                let mut sh = s.borrow_mut();
                sh.log.push_str(&parts.join(" "));
                sh.log.push('\n');
            })?,
        )?;
    }

    // _http (JsHostApi): synchronous HTTP with the `complete` callback
    // form supported (callback invoked with the response, returns null).
    {
        globals.set("_http", Function::new(ctx.clone(), http_native)?)?;
    }

    {
        let s = shared.clone();
        globals.set(
            "cancelByTag",
            Function::new(ctx.clone(), move |args: Rest<Value<'_>>| {
                if let Some(first) = args.first() {
                    s.borrow_mut().cancelled_tags.push(value_to_json(first));
                }
            })?,
        )?;
    }

    {
        let s = shared.clone();
        globals.set(
            "getProxy",
            Function::new(ctx.clone(), move |args: Rest<Value<'_>>| {
                let local = args.first().map(|v| js_truthy(v)).unwrap_or(false);
                proxy_js_url(&s.borrow().proxy_base_url, local)
            })?,
        )?;
    }
    {
        let s = shared.clone();
        globals.set(
            "js2Proxy",
            Function::new(ctx.clone(), move |args: Rest<Value<'_>>| {
                let dynamic_ = args.first().map(|v| js_truthy(v)).unwrap_or(false);
                let site_type = args.get(1).map(js_to_string).unwrap_or_default();
                let site_key_arg = args.get(2).map(js_to_string).unwrap_or_default();
                let url = args.get(3).map(js_to_string).unwrap_or_default();
                let headers = args.get(4).map(value_to_json).unwrap_or_else(|| json!({}));
                let effective_key = if site_key_arg.is_empty() {
                    HIKER_SITE_KEY
                } else {
                    &site_key_arg
                };
                format!(
                    "{}&from=catvod&siteType={}&siteKey={}&header={}&url={}",
                    proxy_js_url(&s.borrow().proxy_base_url, !dynamic_),
                    site_type,
                    url_encode_component(effective_key),
                    url_encode_component(&headers.to_string()),
                    url_encode_component(&url),
                )
            })?,
        )?;
    }

    // local: { get, set, delete } over the shared KV store. Key prefixing
    // matches JsHostApi._localKey: `cache_{rule}_{key}` / `cache_{key}`.
    {
        let local = Object::new(ctx.clone())?;
        let s = shared.clone();
        local.set(
            "get",
            Function::new(ctx.clone(), move |args: Rest<Value<'_>>| {
                let rule = args.first().map(js_to_string).unwrap_or_default();
                let key = args.get(1).map(js_to_string).unwrap_or_default();
                s.borrow_mut().kv.get(HIKER_SITE_KEY, &local_key(&rule, &key))
            })?,
        )?;
        let s = shared.clone();
        local.set(
            "set",
            Function::new(ctx.clone(), move |args: Rest<Value<'_>>| {
                let rule = args.first().map(js_to_string).unwrap_or_default();
                let key = args.get(1).map(js_to_string).unwrap_or_default();
                let value = args.get(2).map(js_to_string).unwrap_or_default();
                s.borrow_mut()
                    .kv
                    .set(HIKER_SITE_KEY, &local_key(&rule, &key), &value);
            })?,
        )?;
        let s = shared.clone();
        local.set(
            "delete",
            Function::new(ctx.clone(), move |args: Rest<Value<'_>>| {
                let rule = args.first().map(js_to_string).unwrap_or_default();
                let key = args.get(1).map(js_to_string).unwrap_or_default();
                s.borrow_mut().kv.delete(HIKER_SITE_KEY, &local_key(&rule, &key));
            })?,
        )?;
        globals.set("local", local)?;
    }

    // __hikerCapture: result wins over preresult, as in the Dart worker.
    {
        let s = shared.clone();
        globals.set(
            "__hikerCapture",
            Function::new(ctx.clone(), move |args: Rest<Value<'_>>| {
                if args.len() >= 2 {
                    let kind = js_to_string(&args[0]);
                    let payload = js_to_string(&args[1]);
                    let mut sh = s.borrow_mut();
                    if sh.capture_kind.as_deref() != Some("result") || kind == "result" {
                        sh.capture_kind = Some(kind);
                        sh.capture_payload = Some(payload);
                    }
                }
            })?,
        )?;
    }

    // File bridge (paths clamped to files_root, same normalisation and
    // prefix rule as the Dart worker's `checkedPath`).
    {
        let s = shared.clone();
        globals.set(
            "__hikerWriteFile",
            Function::new(ctx.clone(), move |args: Rest<Value<'_>>| {
                let path = args.first().map(js_to_string).unwrap_or_default();
                let content = args.get(1).map(js_to_string).unwrap_or_default();
                match checked_path(&s.borrow().files_root, &path) {
                    Some(p) => write_file_bytes(&p, content.as_bytes()),
                    None => false,
                }
            })?,
        )?;
        let s = shared.clone();
        globals.set(
            "__hikerWriteFileBytes",
            Function::new(ctx.clone(), move |args: Rest<Value<'_>>| {
                let path = args.first().map(js_to_string).unwrap_or_default();
                let b64 = args.get(1).map(js_to_string).unwrap_or_default();
                match checked_path(&s.borrow().files_root, &path) {
                    Some(p) => match base64::engine::general_purpose::STANDARD.decode(&b64) {
                        Ok(bytes) => write_file_bytes(&p, &bytes),
                        Err(_) => false,
                    },
                    None => false,
                }
            })?,
        )?;
        let s = shared.clone();
        globals.set(
            "__hikerReadFile",
            Function::new(ctx.clone(), move |args: Rest<Value<'_>>| {
                let path = args.first().map(js_to_string).unwrap_or_default();
                match checked_path(&s.borrow().files_root, &path) {
                    Some(p) => read_file_string(&p),
                    None => None,
                }
            })?,
        )?;
        let s = shared.clone();
        globals.set(
            "__hikerReadFileBytes",
            Function::new(ctx.clone(), move |args: Rest<Value<'_>>| {
                let path = args.first().map(js_to_string).unwrap_or_default();
                match checked_path(&s.borrow().files_root, &path) {
                    Some(p) => read_file_bytes(&p).map(|b| {
                        base64::engine::general_purpose::STANDARD.encode(b)
                    }),
                    None => None,
                }
            })?,
        )?;
        let s = shared.clone();
        globals.set(
            "__hikerFileExist",
            Function::new(ctx.clone(), move |args: Rest<Value<'_>>| {
                let path = args.first().map(js_to_string).unwrap_or_default();
                match checked_path(&s.borrow().files_root, &path) {
                    Some(p) => p.exists(),
                    None => false,
                }
            })?,
        )?;
        let s = shared.clone();
        globals.set(
            "__hikerDeleteFile",
            Function::new(ctx.clone(), move |args: Rest<Value<'_>>| {
                let path = args.first().map(js_to_string).unwrap_or_default();
                match checked_path(&s.borrow().files_root, &path) {
                    Some(p) => {
                        if p.exists() {
                            let _ = std::fs::remove_file(&p);
                        }
                        true
                    }
                    None => false,
                }
            })?,
        )?;
    }

    Ok(())
}

fn js_truthy(v: &Value<'_>) -> bool {
    if let Some(b) = v.as_bool() {
        return b;
    }
    if let Some(n) = v.as_int() {
        return n != 0;
    }
    if let Some(n) = v.as_float() {
        return n != 0.0;
    }
    if let Some(s) = v.as_string() {
        let s = s.to_string().unwrap_or_default();
        return s == "true" || s == "1";
    }
    false
}

fn local_key(rule: &str, key: &str) -> String {
    if rule.is_empty() {
        format!("cache_{key}")
    } else {
        format!("cache_{rule}_{key}")
    }
}

fn proxy_js_url(base: &str, local: bool) -> String {
    // The Dart worker passes an empty proxy base for Hiker, so this is
    // the relative form today; the parameter is honoured verbatim.
    let _ = local;
    format!("{base}proxy?do=js&siteKey={}", url_encode_component(HIKER_SITE_KEY))
}

fn url_encode_component(s: &str) -> String {
    // encodeURIComponent: everything except A-Z a-z 0-9 - _ . ! ~ * ' ( )
    let mut out = String::with_capacity(s.len());
    for b in s.bytes() {
        match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'!' | b'~'
            | b'*' | b'\'' | b'(' | b')' => out.push(b as char),
            _ => out.push_str(&format!("%{b:02X}")),
        }
    }
    out
}

// ---------------------------------------------------------------------------
// File bridge helpers
// ---------------------------------------------------------------------------

/// Lexical path normalisation ('.'/'..' resolution without touching the
/// filesystem), identical to the Dart worker's `_normalizePath`.
fn normalize_path(path: &str) -> String {
    let is_abs = path.starts_with('/');
    let mut parts: Vec<&str> = Vec::new();
    for seg in path.split('/') {
        if seg.is_empty() || seg == "." {
            continue;
        }
        if seg == ".." {
            parts.pop();
            continue;
        }
        parts.push(seg);
    }
    let joined = parts.join("/");
    if is_abs {
        format!("/{joined}")
    } else {
        joined
    }
}

fn checked_path(root: &Path, arg: &str) -> Option<PathBuf> {
    let root_norm = normalize_path(&root.to_string_lossy());
    let p = normalize_path(arg);
    if root_norm.is_empty() || p.is_empty() {
        return None;
    }
    if p != root_norm && !p.starts_with(&format!("{root_norm}/")) {
        return None;
    }
    Some(PathBuf::from(p))
}

fn write_file_bytes(path: &Path, bytes: &[u8]) -> bool {
    if let Some(parent) = path.parent() {
        if std::fs::create_dir_all(parent).is_err() {
            return false;
        }
    }
    std::fs::write(path, bytes).is_ok()
}

fn read_file_string(path: &Path) -> Option<String> {
    std::fs::read(path)
        .ok()
        .map(|b| String::from_utf8_lossy(&b).into_owned())
}

fn read_file_bytes(path: &Path) -> Option<Vec<u8>> {
    std::fs::read(path).ok()
}

// ---------------------------------------------------------------------------
// KV store (local_store.json, shared with the Dart eval port)
// ---------------------------------------------------------------------------

/// Flat `id|key` -> string map persisted as one JSON object, load-once
/// per eval and written through on every mutation — the exact behaviour
/// of the Dart worker's `_HikerKeyValueStore` (a corrupt file reads as
/// empty and never throws).
struct KvStore {
    dir: PathBuf,
    mem: HashMap<String, String>,
    loaded: bool,
}

impl KvStore {
    fn load(cache_dir: &str) -> Self {
        KvStore {
            dir: PathBuf::from(cache_dir),
            mem: HashMap::new(),
            loaded: false,
        }
    }

    fn file(&self) -> PathBuf {
        self.dir.join("local_store.json")
    }

    fn ensure_load(&mut self) {
        if self.loaded {
            return;
        }
        self.loaded = true;
        if let Ok(raw) = std::fs::read_to_string(self.file()) {
            if let Ok(Json::Object(map)) = serde_json::from_str::<Json>(&raw) {
                for (k, v) in map {
                    self.mem.insert(k, json_scalar_to_string(&v));
                }
            }
        }
    }

    fn persist(&self) {
        let _ = std::fs::create_dir_all(&self.dir);
        let map: JsonMap = self
            .mem
            .iter()
            .map(|(k, v)| (k.clone(), Json::String(v.clone())))
            .collect();
        let _ = std::fs::write(self.file(), Json::Object(map).to_string());
    }

    fn get(&mut self, id: &str, key: &str) -> String {
        self.ensure_load();
        self.mem
            .get(&format!("{id}|{key}"))
            .cloned()
            .unwrap_or_default()
    }

    fn set(&mut self, id: &str, key: &str, value: &str) {
        self.ensure_load();
        self.mem.insert(format!("{id}|{key}"), value.to_string());
        self.persist();
    }

    fn delete(&mut self, id: &str, key: &str) {
        self.ensure_load();
        self.mem.remove(&format!("{id}|{key}"));
        self.persist();
    }
}

pub(crate) fn json_scalar_to_string(v: &Json) -> String {
    match v {
        Json::String(s) => s.clone(),
        Json::Null => "null".to_string(),
        other => other.to_string(),
    }
}

// ---------------------------------------------------------------------------
// Embedded JS shim: `req`/`http` over `_http`, console, global aliases.
// Semantically identical to tvbox_core host_api.dart's `_httpShimCode`,
// plus the console the Dart bridge provides natively.
// ---------------------------------------------------------------------------

const HTTP_SHIM_JS: &str = r#"
(function () {
  if (typeof console === 'undefined') {
    var __mk = function () {
      return function () {
        var parts = [];
        for (var i = 0; i < arguments.length; i++) {
          var a = arguments[i];
          parts.push(typeof a === 'string' ? a : String(a));
        }
        __hkLog(parts.join(' '));
      };
    };
    globalThis.console = { log: __mk(), error: __mk(), warn: __mk(), info: __mk() };
  }
  globalThis.req = function (url, options) {
    return http(url, Object.assign({ async: false }, options));
  };
  globalThis.http = function (url, options) {
    options = options || {};
    if (options.async === false) return _http(url, options);
    return new Promise(function (resolve) {
      _http(url, Object.assign({
        complete: function (res) { resolve(res); }
      }, options));
    }).catch(function (err) {
      console.error(err && err.name, err && err.message, err && err.stack);
      return { ok: false, status: 500, url: url };
    });
  };
  function safeDef(prop, desc) {
    if (!Object.prototype.hasOwnProperty.call(globalThis, prop)) {
      Object.defineProperty(globalThis, prop, desc);
    }
  }
  safeDef('global', { enumerable: true, get: function () { return globalThis; }, set: function () {} });
  safeDef('window', { enumerable: true, get: function () { return globalThis; }, set: function () {} });
  safeDef('self',   { enumerable: true, get: function () { return globalThis; }, set: function () {} });
})();
"#;

// ---------------------------------------------------------------------------
// Unit tests (pure logic; the engine-level tests run a real QuickJS)
// ---------------------------------------------------------------------------

#[cfg(test)]
mod tests {
    use super::*;

    fn temp_dir(tag: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!("hiker_engine_test_{tag}"));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn kv_round_trip_and_disk_format() {
        let dir = temp_dir("kv");
        let cache = dir.to_string_lossy().into_owned();
        let mut kv = KvStore::load(&cache);
        kv.set("__hiker__", "cache_r_k", "v1");
        // On-disk shape must be the Dart store's: flat `id|key` JSON map.
        let raw = std::fs::read_to_string(dir.join("local_store.json")).unwrap();
        let parsed: Json = serde_json::from_str(&raw).unwrap();
        assert_eq!(parsed["__hiker__|cache_r_k"], json!("v1"));
        // A fresh store over the same dir reads it back (fallback path
        // shares storage with the Dart worker).
        let mut kv2 = KvStore::load(&cache);
        assert_eq!(kv2.get("__hiker__", "cache_r_k"), "v1");
        assert_eq!(kv2.get("__hiker__", "cache_missing"), "");
        kv2.delete("__hiker__", "cache_r_k");
        assert_eq!(kv2.get("__hiker__", "cache_r_k"), "");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn kv_corrupt_file_reads_as_empty() {
        let dir = temp_dir("kvbad");
        std::fs::write(dir.join("local_store.json"), "{not json").unwrap();
        let mut kv = KvStore::load(&dir.to_string_lossy());
        assert_eq!(kv.get("__hiker__", "cache_x"), "");
        kv.set("__hiker__", "cache_x", "ok");
        assert_eq!(kv.get("__hiker__", "cache_x"), "ok");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn local_key_prefixing() {
        assert_eq!(local_key("", "k"), "cache_k");
        assert_eq!(local_key("rule", "k"), "cache_rule_k");
    }

    #[test]
    fn path_clamp_accepts_inside_and_refuses_escape() {
        let root = Path::new("/data/hiker_files");
        assert_eq!(
            checked_path(root, "/data/hiker_files/a/b.txt"),
            Some(PathBuf::from("/data/hiker_files/a/b.txt"))
        );
        assert_eq!(
            checked_path(root, "/data/hiker_files/sub/../x.txt"),
            Some(PathBuf::from("/data/hiker_files/x.txt"))
        );
        assert_eq!(checked_path(root, "/data/hiker_files/../secret"), None);
        assert_eq!(checked_path(root, "/data/other/x"), None);
        assert_eq!(checked_path(root, "/data/hiker_files_evil/x"), None);
    }

    #[test]
    fn normalize_path_resolves_dots() {
        assert_eq!(normalize_path("/a/./b/../c"), "/a/c");
        assert_eq!(normalize_path("a//b/"), "a/b");
        assert_eq!(normalize_path("/../x"), "/x");
    }

    #[test]
    fn charset_switch_decodes_like_dart() {
        // GBK bytes for 中文.
        let gbk = [0xD6, 0xD0, 0xCE, 0xC4];
        let mut headers = JsonMap::new();
        headers.insert(
            "content-type".into(),
            Json::String("text/html; charset=GBK".into()),
        );
        assert_eq!(crate::hiker_http::decode_text(&gbk, &headers), "中文");
        // Unknown labels fall back to UTF-8 lossy, never throw.
        let mut h2 = JsonMap::new();
        h2.insert(
            "content-type".into(),
            Json::String("text/html; charset=shift_jis".into()),
        );
        assert_eq!(crate::hiker_http::decode_text("abc".as_bytes(), &h2), "abc");
        // latin1 is byte preserving.
        let mut h3 = JsonMap::new();
        h3.insert(
            "content-type".into(),
            Json::String("text/html; charset=latin1".into()),
        );
        assert_eq!(crate::hiker_http::decode_text(&[0xE9], &h3), "é");
        // No content-type at all -> UTF-8.
        assert_eq!(crate::hiker_http::decode_text("中文".as_bytes(), &JsonMap::new()), "中文");
    }

    #[test]
    fn encode_component_matches_js() {
        assert_eq!(url_encode_component("a b&c=d"), "a%20b%26c%3Dd");
        assert_eq!(url_encode_component("!~*'()-_."), "!~*'()-_.");
        assert_eq!(crate::hiker_http::url_query_encode("a b&c"), "a+b%26c");
    }

    #[test]
    fn engine_eval_capture_and_tail() {
        let dir = temp_dir("eval");
        let req = EvalRequest {
            script: "__hikerCapture('result', JSON.stringify([{title:'x'}]));"
                .to_string(),
            tail: Some("'https://example.com/a.m3u8'".to_string()),
            shim_js: String::new(),
            files_root: dir.join("files").to_string_lossy().into_owned(),
            cache_dir: dir.join("cache").to_string_lossy().into_owned(),
            proxy_base_url: String::new(),
            timeout_ms: 30_000,
        };
        let out = eval(req).expect("eval should succeed");
        assert_eq!(out.kind.as_deref(), Some("result"));
        assert_eq!(out.result.as_deref(), Some("[{\"title\":\"x\"}]"));
        assert_eq!(out.value.as_deref(), Some("https://example.com/a.m3u8"));
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn engine_preresult_does_not_override_result() {
        let dir = temp_dir("eval2");
        let req = EvalRequest {
            script: "__hikerCapture('result', 'R'); __hikerCapture('preresult', 'P');"
                .to_string(),
            tail: None,
            shim_js: String::new(),
            files_root: dir.join("files").to_string_lossy().into_owned(),
            cache_dir: dir.join("cache").to_string_lossy().into_owned(),
            proxy_base_url: String::new(),
            timeout_ms: 30_000,
        };
        let out = eval(req).expect("eval should succeed");
        assert_eq!(out.result.as_deref(), Some("R"));
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn engine_js_error_is_failure_with_text() {
        let dir = temp_dir("eval3");
        let req = EvalRequest {
            script: "throw new Error('规则炸了');".to_string(),
            tail: None,
            shim_js: String::new(),
            files_root: dir.join("files").to_string_lossy().into_owned(),
            cache_dir: dir.join("cache").to_string_lossy().into_owned(),
            proxy_base_url: String::new(),
            timeout_ms: 30_000,
        };
        let err = eval(req).expect_err("throwing script must fail");
        assert!(err.error.contains("规则炸了"), "got: {}", err.error);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn engine_local_and_file_bridge() {
        let dir = temp_dir("eval4");
        let files_root = dir.join("files");
        let req = EvalRequest {
            script: format!(
                "local.set('r','k','存值'); \
                 __hikerWriteFile({root} + '/a/b.txt', '内容'); \
                 __hikerCapture('result', local.get('r','k') + '|' + __hikerReadFile({root} + '/a/b.txt'));",
                root = json!(files_root.to_string_lossy())
            ),
            tail: None,
            shim_js: String::new(),
            files_root: files_root.to_string_lossy().into_owned(),
            cache_dir: dir.join("cache").to_string_lossy().into_owned(),
            proxy_base_url: String::new(),
            timeout_ms: 30_000,
        };
        let out = eval(req).expect("eval should succeed");
        assert_eq!(out.result.as_deref(), Some("存值|内容"));
        // Escape attempt must be refused.
        let req2 = EvalRequest {
            script: "__hikerCapture('result', String(__hikerFileExist('/etc/passwd')));"
                .to_string(),
            tail: None,
            shim_js: String::new(),
            files_root: files_root.to_string_lossy().into_owned(),
            cache_dir: dir.join("cache").to_string_lossy().into_owned(),
            proxy_base_url: String::new(),
            timeout_ms: 30_000,
        };
        let out2 = eval(req2).expect("eval should succeed");
        assert_eq!(out2.result.as_deref(), Some("false"));
        let _ = std::fs::remove_dir_all(&dir);
    }
}
