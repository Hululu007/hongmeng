// AIDL 契约（docs/plugin/QJS-PROCESS-ISOLATION-DESIGN.md §3.2）：主进程 ↔ :qjs
// 引擎进程。仅在宿主 APK 内使用（同 app 绑定，exported=false），故与 py 插件
// 的跨包 AIDL 不同——不需要同名同包的第二份。
//
// 通道形态：字符串入出（六方法结果本就是 JSON 字符串，Binder String 直传零
// 转换）；大载荷（proxyLocal 的 MB 级响应体）走文件中转，此处只回元数据。
package com.dsplayer.ds_player.qjs;

interface IQjsEngine {
    /// 健康检查 → {"success":true,"python":..} 形态对齐 py：{"success":true,"pid":N}
    String ping();

    /// 引导引擎进程内的 Dart 运行时（headless FlutterEngine + qjsMain）。
    /// 幂等：已引导直接返回。configJson 携带 cacheDir/libPath/workerLog 等
    /// 宿主解析好的路径（引擎进程不调 path_provider，见设计 §3.1）
    String bootstrap(String configJson);

    /// 开一个源会话：key=siteKey，api/ext/configJson 由宿主注入。
    /// 返回 {"success":true} 或 {"success":false,"error":..}
    String openSession(String siteKey, String api, String ext, String configJson);

    /// 六方法之一。sessionKey=siteKey，method=home/category/detail/search/play，
    /// argsJson=JSON 数组字符串。返回引擎产出的 JSON 字符串（含 result 包装）
    String call(String sessionKey, String method, String argsJson);

    /// 关会话（切源互斥/空闲释放）
    String closeSession(String sessionKey);

    /// 大载荷通道：取上次 proxyLocal 落盘的槽文件元数据
    String proxy(String sessionKey, String requestJson);

    /// agent 临时脚本求值（Phase C）：引擎进程内 pool 的 eval 路径复用
    String eval(String code);

    /// 自杀以验证崩溃恢复链路（debugCrash，仅 debug 生效）
    String crashForTest();

    /// 进程退出（空闲释放/超时强杀语义）
    void shutdown();
}
