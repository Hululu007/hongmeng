/// 第三方组件归属声明（B4-1，2026-10-19）。
///
/// 新增第三方依赖（pub 包、native so、AAR/插件）时在这里补一条，
/// 关于页自动展示。
///
/// 分组原则：
/// - `bundled`：随本体分发的组件（须履行其许可义务）；
/// - `plugins`：独立分发的插件 APK，各自许可独立（不改变本体闭源性质，
///   但插件自身分发时须履行对应义务）；
/// - `devOnly`：仅构建期使用，不进可分发包。
///
/// 每条的 [note] 写「义务要点」而不是复述许可证全文——许可证全文由 Flutter
/// 自带的 LicenseRegistry 页（about 页底部「第三方软件许可」）展示 pub 侧
/// 依赖的原文；本清单补的是 **native/二进制与插件** 这些 LicenseRegistry
/// 覆盖不到的部分。
library;

/// 一条归属声明
class AttributionEntry {
  const AttributionEntry({
    required this.name,
    required this.license,
    this.version,
    this.note,
    this.homepage,
  });

  final String name;
  final String license;

  /// 版本/构建标识（可空）
  final String? version;

  /// 义务要点（一句话；不写长文）
  final String? note;

  final String? homepage;
}

/// 归属声明分组
class AttributionGroup {
  const AttributionGroup({
    required this.title,
    required this.blurb,
    required this.entries,
  });

  final String title;

  /// 组说明（例如「随本体分发」/「独立插件」）
  final String blurb;

  final List<AttributionEntry> entries;
}

/// 全部归属声明（关于页渲染顺序即本列表顺序）
const kAttributions = <AttributionGroup>[
  AttributionGroup(
    title: '随本体分发的第三方组件',
    blurb: '以下组件随安装包分发，已按各自许可证要求保留归属声明。',
    entries: [
      AttributionEntry(
        name: 'Flutter / Dart 运行时',
        license: 'BSD-3-Clause',
        version: 'Flutter 3.47.2',
        homepage: 'flutter.dev',
      ),
      AttributionEntry(
        name: 'media_kit / libmpv',
        license: 'MIT（media_kit）；MPV LGPL-2.1-or-later',
        version: 'media_kit fork 08b7b941',
        note: 'libmpv.so 构建旗标为 --disable-gpl，以 LGPL 方式分发',
        homepage: 'github.com/media-kit/media-kit',
      ),
      AttributionEntry(
        name: 'AndroidX / Media3',
        license: 'Apache-2.0',
        note: '含 FongMi fork 镜像的 media3 构件（POM 声明为官方 androidx 构件）',
      ),
      AttributionEntry(
        name: 'canvas_danmaku',
        license: 'MIT',
        note: '弹幕渲染，上游 Predidit/canvas_danmaku',
      ),
      AttributionEntry(
        name: 'Anime4K shader',
        license: 'MIT',
        note: '超分 GLSL 着色器（bloc97/Anime4K）',
      ),
      AttributionEntry(
        name: '其他 pub.dev 依赖',
        license: '见「第三方软件许可」页',
        note: '数十个 MIT/BSD/Apache-2.0 包，许可原文由 Flutter LicenseRegistry 汇总展示',
      ),
    ],
  ),
  AttributionGroup(
    title: '独立插件（单独分发）',
    blurb: '插件为独立安装包，各自许可独立，不随本体捆绑。',
    entries: [
      AttributionEntry(
        name: 'MPV 内核插件',
        license: 'LGPL-2.1-or-later（libmpv/FFmpeg）',
        note: 'FFmpeg 以 --disable-gpl 构建；如后续改用含 GPL 组件的构建，'
            '须随插件提供对应源码或书面要约',
      ),
      AttributionEntry(
        name: 'FFmpeg 软解插件',
        license: 'GPL-3.0（FFmpeg --enable-gpl --enable-version3）',
        note: '**含 GPL 组件**：独立分发，分发时须提供该 FFmpeg 构建的对应源码'
            '（或 GPLv3 §6 允许的书面要约）；不影响本体闭源',
      ),
      AttributionEntry(
        name: 'IJK 内核插件',
        license: 'LGPL-2.1（ijkplayer/FFmpeg，--disable-gpl）；'
            '包装层 Apache-2.0；OpenSSL Apache-2.0',
        note: 'gsyvideoplayer-ex_so 13.2.1（FFmpeg n5.1.10 + OpenSSL 3.5.9）',
      ),
      AttributionEntry(
        name: 'QJS 引擎插件',
        license: 'LGPL-3.0（Operit 衍生 C 层）；QuickJS MIT',
        note: '动态库形式分发、可替换；须提供该库源码获取方式',
      ),
      AttributionEntry(
        name: 'Python / Node / PHP 运行时插件',
        license: '各自上游许可（Python PSF / Node MIT / PHP PHP-3.01）',
        note: '运行时为独立进程，插件包内随附各自许可声明',
      ),
    ],
  ),
  AttributionGroup(
    title: '本软件原创部分',
    blurb: '以下为本项目自有实现，不含第三方 GPL 派生代码。',
    entries: [
      AttributionEntry(
        name: '播放器内核层',
        license: '自有版权',
        note: 'PlayerKernel 平台层 + 自研 MpvKernel / ExoKernel 接入 + '
            '共享控制层（本仓自研，2026-10-19 起统一）',
      ),
      AttributionEntry(
        name: '嗅探引擎',
        license: '自有版权',
        note: '候选治理/剥壳/规则链为本项目实现（pup-sniffer 亦为同作者项目）',
      ),
      AttributionEntry(
        name: '规则源协议与业务层',
        license: '自有版权',
      ),
    ],
  ),
];
