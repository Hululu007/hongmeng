# 多源合映 Rust 构建步脚手架（规格单评审项 2 / 第一节）

> 状态：本体已整搬＋构建步已接真（2026-12-01 番茄一期批）。fqapi_core 本体
> （59,435 行 Rust：签名/设备注册/端点）已整目录搬入；构建脚本换成凡人现行
> 真脚本（FRB 绑定再生＋双 ABI 交叉编译＋jniLibs 落位，NDK 钉 28.2.13676358）；
> gradle 校验升级为 ELF 头核验。开关默认仍关——出包时先跑构建脚本产出 .so、
> 再以 duoyuanRustEnabled=true 构建（或改 gradle.properties 默认值），
> 开关关时本段不注册任何任务、不改变既有构建行为。本机无 Cargo/JDK，
> 真编译与 gradle 任务真跑未验。

## 目录约定

- crate 根就放在本目录：`rust/Cargo.toml`（package 名 `fqapi_core`，`[lib] name =
  "fqapi_core"`，crate-type 含 cdylib）——与凡人参照树布局一致（凡人 rust/ 即 crate 根，
  含 src/、build.rs、Cargo.lock、tests/、testdata/），搬入时整目录对位覆盖，本 README 保留。
- `flutter_rust_bridge.yaml` 放在仓库根（凡人同位），随一期搬入。
- 产物：`libfqapi_core.so` 落 `android/app/src/main/jniLibs/<abi>/`（arm64-v8a、
  armeabi-v7a），由 Flutter 侧 flutter_rust_bridge FFI 进程内加载（无独立后端进程）。

## 构建开关与接入点

- 开关：`android/gradle.properties` 的 `duoyuanRustEnabled`（默认 `false`）。
- 构建脚本：`rust/build_rust_backend.sh`（cargo ndk 交叉编译 → jniLibs），
  凡人侧对应物是其 scripts/build_rust_backend.ps1/.sh，本仓照此形态。
- gradle 接入：`android/app/build.gradle.kts` 尾部「多源合映 Rust 脚手架」段——开关开启时
  注册 `verifyFqapiCore` 校验任务并挂到全部 `merge*NativeLibs` 任务前（照凡人
  verifyRequiredNativeLibraries 的挂法）：jniLibs 缺 `libfqapi_core.so` 直接构建失败
  并给出中文提示，防「没编 Rust 也出包」的假绿。开关关闭时该段不注册任何任务。
- 注意 gradle.properties 已有 `org.gradle.offline=true` 钉死：cargo 构建走自己的
  工具链与缓存，不受 gradle 离线开关影响；CI/出包机需另行装好 rust 工具链 +
  `cargo install cargo-ndk` + Android NDK。

## 一期搬入清单（番茄一期批已执行，状态逐项标注）

1. ✅ fqapi_core 本体整搬（59,435 行：签名/设备注册/端点，凡人 rust/ 整目录对位）。
2. ✅ pubspec 新增 `flutter_rust_bridge: 2.13.0`（凡人同钉）及番茄链依赖组
   （riverpod/shared_preferences/flutter_secure_storage/flutter_lucide）。
3. ✅ Dart 侧 ApiClient 门面 + 首页簇（material→material_ui 转换，规格单第一节；
   落点 lib/services/fanqie/ 与 lib/pages/fanqie/）。
4. bytevc2 附随项（规格单第一节 B 类）：二期事项——转码器 libbvc2transcode.so
   在 DS 的装载复核 + 验包必备集补列（生产播放路修复在凡人侧先行，修好随链搬）。
5. Android DNS 定性（已定）：fqapi_core 的上游请求在 Rust 内自做（upstream/
   客户端），属「非 bionic 运行时自做域名请求」形态——凡人现行做法是设备
   画像与上游主机走 IP/内置解析口径且已在凡人真机跑通，多源合映照搬同一核心
   同一口径，不另改；真机 DNS 行为随一期真机验一并核（docs/reference/
   android-dns-solution.go 的方案是兜底选项，代码层暂不动）。
6. 出包验包：APK 解包核对 jniLibs 内 libfqapi_core.so 在位且 ABI 齐
   （资产形态验包纪律，勿只看构建绿）——随首个可装包批执行。
