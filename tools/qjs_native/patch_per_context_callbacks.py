# -*- coding: utf-8 -*-
"""quickjs_bridge.c：全局回调 → per-context 回调（根治跨 isolate SIGABRT）。

背景（docs/plugin/QJS-PROCESS-ISOLATION-DESIGN.md §六·五）：
原 so 的 host_call / module_load / normalize 是三个**文件级全局变量**，
`qjs_set_callbacks` 无 runtime 参数——任何新引擎（新 isolate）一创建就覆盖
旧值。若旧 isolate 仍有 native 任务在跑（dr2 同步 req、wasm 解密），它回调时
命中新 isolate 的 Dart 闭包 → Dart VM 判定
"Cannot invoke native callback from a different isolate" → SIGABRT 闪退。

本补丁把回调表挂到 JSContext 的 opaque 上，实现 per-engine 注册：
- 新增 QjsCallbacks 结构 + callbacks_of(ctx) 取用
- qjs_set_callbacks(ctx, ...) 新增首参（ABI 变更）
- 新增 qjs_clear_callbacks(ctx) 供 Dart dispose 释放
- 三处 trampoline（host/module/normalize）改从 ctx 取回调

用法：python tools/qjs_native/patch_per_context_callbacks.py <quickjs_bridge.c>
幂等：已打过补丁则跳过。
"""
import io
import sys

GLOBALS_OLD = """static QJSHostCall g_host_call = NULL;
static QJSModuleLoad g_module_load = NULL;
static QJSNormalize g_normalize = NULL;

QJS_API void qjs_set_callbacks(QJSHostCall host_call, QJSModuleLoad module_load,
                               QJSNormalize normalize) {
  g_host_call = host_call;
  g_module_load = module_load;
  g_normalize = normalize;
}"""

GLOBALS_NEW = """/* Per-engine 回调表（DsPlayer 补丁，根治跨 isolate SIGABRT）。
 *
 * 旧实现是三个文件级全局变量：qjs_set_callbacks 无 ctx 参数，任何新引擎
 * 一创建就覆盖旧值。此时若旧 isolate 仍有 native 任务在跑（dr2 的同步 req、
 * wasm 解密），它回调时命中新 isolate 的 Dart 闭包 → Dart VM 判定
 * "Cannot invoke native callback from a different isolate" → SIGABRT 闪退。
 *
 * 改为按 JSContext 存储（JS_GetContextOpaque）：每个引擎在自己的 ctx 注册，
 * 互不干扰；引擎 dispose 时调 qjs_clear_callbacks 释放。 */
typedef struct QjsCallbacks {
  QJSHostCall host_call;
  QJSModuleLoad module_load;
  QJSNormalize normalize;
} QjsCallbacks;

static QjsCallbacks *callbacks_of(JSContext *ctx) {
  return (QjsCallbacks *)JS_GetContextOpaque(ctx);
}

/* ABI 变更：首参为 ctx（Dart 侧 QjsBridge.setCallbacks(ctx, ...) 对应） */
QJS_API void qjs_set_callbacks(void *ctx_ptr, QJSHostCall host_call,
                               QJSModuleLoad module_load,
                               QJSNormalize normalize) {
  JSContext *ctx = (JSContext *)ctx_ptr;
  if (!ctx) return;
  QjsCallbacks *cb = callbacks_of(ctx);
  if (!cb) {
    cb = (QjsCallbacks *)malloc(sizeof(QjsCallbacks));
    if (!cb) return;
    cb->host_call = NULL;
    cb->module_load = NULL;
    cb->normalize = NULL;
    JS_SetContextOpaque(ctx, cb);
  }
  cb->host_call = host_call;
  cb->module_load = module_load;
  cb->normalize = normalize;
}

/* 释放回调表（Dart dispose 在 qjs_free_context 之前调用） */
QJS_API void qjs_clear_callbacks(void *ctx_ptr) {
  JSContext *ctx = (JSContext *)ctx_ptr;
  if (!ctx) return;
  QjsCallbacks *cb = callbacks_of(ctx);
  if (cb) {
    free(cb);
    JS_SetContextOpaque(ctx, NULL);
  }
}"""

REPLACEMENTS = [
    (GLOBALS_OLD, GLOBALS_NEW, 'globals'),
    ("""  (void)opaque;
  if (!g_module_load) {
    JS_ThrowInternalError(ctx, "Failed to load module, the ModuleLoader can not be null!");
    return NULL;
  }
  uint8_t *buf = NULL;
  int32_t len = 0;
  int32_t mode = g_module_load(ctx, module_name, &buf, &len);""",
     """  (void)opaque;
  QjsCallbacks *cb = callbacks_of(ctx);
  if (!cb || !cb->module_load) {
    JS_ThrowInternalError(ctx, "Failed to load module, the ModuleLoader can not be null!");
    return NULL;
  }
  uint8_t *buf = NULL;
  int32_t len = 0;
  int32_t mode = cb->module_load(ctx, module_name, &buf, &len);""", 'module_load'),
    ("""  (void)opaque;
  if (!g_normalize) {""",
     """  (void)opaque;
  QjsCallbacks *cb = callbacks_of(ctx);
  if (!cb || !cb->normalize) {""", 'normalize_if'),
    ("""  if (g_normalize(base_name, name, &out) == 1 && out) {""",
     """  if (cb->normalize(base_name, name, &out) == 1 && out) {""", 'normalize_call'),
    ("""  JSValue ret = JS_UNDEFINED;
  if (g_host_call) {
    g_host_call((int32_t)magic, ctx, (int32_t)argc, argv, &ret);
  }
  return ret;""",
     """  JSValue ret = JS_UNDEFINED;
  QjsCallbacks *cb = callbacks_of(ctx);
  if (cb && cb->host_call) {
    cb->host_call((int32_t)magic, ctx, (int32_t)argc, argv, &ret);
  }
  return ret;""", 'host_call'),
]


def main() -> None:
    if len(sys.argv) < 2:
        raise SystemExit('用法: patch_per_context_callbacks.py <quickjs_bridge.c>')
    path = sys.argv[1]
    s = io.open(path, encoding='utf-8').read()

    if 'QjsCallbacks' in s:
        print('已打过 per-context 补丁，跳过')
        return

    for old, new, tag in REPLACEMENTS:
        if old not in s:
            raise SystemExit(f'补丁锚点未命中（{tag}）：源文件版本可能已变')
        s = s.replace(old, new, 1)

    for residual in ('g_host_call', 'g_module_load', 'g_normalize'):
        if residual in s:
            raise SystemExit(f'补丁后仍有残留全局 {residual}')

    io.open(path, 'w', encoding='utf-8', newline='\n').write(s)
    print(f'per-context 补丁已应用：{path}')


if __name__ == '__main__':
    main()
