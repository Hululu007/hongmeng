# AI 实时字幕模块（aisub）设计

> 状态：部分实施（真机验收待做） ｜ 最后更新：2026-12-02 ｜ 关联代码：lib/services/aisub/

等效自研魔改 FongMi TV 的「AI 实时字幕 / 实时翻译」（本机 ASR
转原文 → LLM 译中文 → 时轴上屏），按模块插件形态落地：识别原
生件与模型全在插件侧，主包只加开关与接线（增量≈0）。原产品代
码不可移植（其 TV/media 仓私有、上游 FongMi/TV 为 GPL Java），
本设计为照功能形态的自研实现，可行性论证见工作区
REPORT_TV_TRANSLATE_PORT.md，施工与验收记录见 REPORT_AISUB.md。

## 一、形态与边界

- moduleId `aisub`，与 actress/hiker 同格进 `fxpKnownModuleIds`
  白名单；管理器 `AisubModuleManager` 照 HikerModuleManager 范
  式（装载器账折算、ModuleVisibility 启停、已装才露出）。
- 露出面：插件中心「功能模块」区模块卡 + 模块主页（状态/启停/
  原生件在位/模型管理/翻译状态/显示缺省/卸载）。
- 模块包载荷：module.json 清单 + `native/arm64-v8a/` 两件
  sherpa-onnx 原生库（libsherpa-onnx-c-api.so、libonnxruntime.so）
  + `native/ffmpeg` 音频旁路件。装载器落盘前逐件验在包内。
- 识别模型不进包：按语种在模块页下载到应用数据目录
  （`aisub/models/<code>/`），包升级/重装不带走；SRT 预生成缓
  存在 `aisub/srt/`。

## 二、管线（P1–P5）

同一播流两路并行，在播内核零接触：

1. **音频旁路（P1）**：模块包 ffmpeg 静态件对播流只解音频，
   输出 16kHz 单声道 s16le PCM；请求头整块透传；直播开断流重
   连；点播 Seek 走输入端 -ss。旁路失败只停字幕不扰播放。
2. **识别分句（P2）**：sherpa-onnx 流式 zipformer（钉版
   1.13.4，C API FFI 子集），100ms 分片喂入、端点断句，token
   时间戳定 cue 时轴；草稿整句替换、定版落表（AiSubSegmenter）。
3. **翻译（P3）**：复用 agent LlmClient + Pref 三项（与 AI 助
   手/DeepSeek 一键预设同源）；定版 cue 攒批（满 8 条/1200 字/
   等 6 秒）编号进编号出回填；失败整批不回填、显示回退原文。
4. **上屏（P4）**：只走 ExternalSubController 的 live 条目 API
   （upsertLiveCues/removeLiveEntry），不另起渲染层。
5. **点播预生成（P5）**：整片跑完落 SRT 缓存（键=播流地址
   sha256），重播按普通外挂字幕加载。

## 三、共存与重对齐口径（定版）

- AI 字幕占现行唯一激活位：开启先关内核侧已挂外挂；用户改选
  任何其它轨道/关闭、或换集清表，会话察觉即自停，不抢回。
- 时轴锚定：引擎流时钟零点 = 旁路起点媒体位置。点播 Seek 跳
  变 >2.5s：对齐点后 cue 作废，旁路与引擎在新位置整段重启。
  直播断流：2 秒后重连、整表清 cue 从当前时点续。
- 显示三态：原文/译文/双语；任何态都不出空文本（译缺回原文，
  双语无译文只出原文一行）。

## 四、选型与体积

- 模型路线：分语种流式模型（英语 72,899,647B / 中英双语
  198,515,629B，逐文件 sha256 以 HF LFS oid 钉死；多语种 8 语
  种约 341MB，逐文件 sha 待打包期回填）。Whisper 系只有离线
  形态、直播要滑窗硬凑，只登记为无流式模型语种的后备路线。
- 下载：逐文件 Range 断点续传 + 大小/sha256 双核落位，进度走
  市场同款 XP 弹窗与 DownloadProgressState。
- 原生件体积：arm64 两件约 25MB 级（以 1.13.4 归档实物为准，
  打包脚本 fetch-native 实拉核数）。

## 五、上架门禁（未过不许上架）

1. FFI 结构体布局对拍：打包脚本 check-bindings 以官方
   sherpa_onnx 1.13.4 Dart 绑定字段序与壳侧绑定对拍，不一致
   即禁出包（布局错位 = 真机原生崩溃）。
2. ffmpeg 输入件：Android bionic + LGPL 构建、ELF64 AArch64
   （脚本验 ELF 并钉 sha256）。glibc 静态件在设备上 DNS 必挂
   （仓内 Android DNS 铁律），不许用。
3. 上架时序：与带 aisub 白名单的版本同步上架（旧版壳会以
   「暂不支持的模块」拒装，先上架等于摆装不上的条目）。
4. 真机验收：识别延迟/识别率/端点手感/长时内存须装机验，
   未验前本状态保持「部分实施」。
