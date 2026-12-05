/// 索引快照全量复算回归（2026-12-05 市场统一方案本线认领件）。
///
/// 判定链（marketCompatOf / marketCoreCompatOf /
/// MarketIndex.parse）任何改动，先过本对账再落码：拿 2026-12-05
/// 盘点时的共享索引快照（test/arch3/fixtures/
/// market_index_20261205.json，plugins 203＋cores 2）全条目过真码，
/// 断言与盘点账逐项对平——总数 203／解析丢弃 0／下架 4／可见 199／
/// 站点 146 红 0／非站点 53 红 15 逐条 id＋原因／cores 2 双绿。
/// 对不上先查判定链是不是漂了，不许改断言凑数；索引本身换代时
/// 换夹具并同步更新本账，须在提交说明里写明。
///
/// 设备口径钉死盘点同款：Android、platformKey='android'、
/// processAbi='arm64-v8a'、appVersion='2026.12.10'（盘点时现行
/// 发布版）、桥指纹 107169241。abiBlocked 按条目 abis 声明对进程
/// ABI 现算（e.abiBlockedOn，与 MarketManager.abiBlockedFor 的
/// 条目侧同口径；内置 descriptor 矩阵是设备探测态、测试恒空）。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/services/plugin_market/market_model.dart';

const _appVersion = '2026.12.10';
const _platformKey = 'android';
const _processAbi = 'arm64-v8a';
const _bridgeHash = 107169241;

/// 非站点红名单（盘点账逐条）：Windows 平台墙 9＋32 位架构镜像 6，
/// id → 判定原因原话。
const _expectedReds = <String, String>{
'mediaProxy-win': '仅 Windows，当前设备不支持安装',
'nodejs-win': '仅 Windows，当前设备不支持安装',
'php-win': '仅 Windows，当前设备不支持安装',
'python-win': '仅 Windows，当前设备不支持安装',
'mpv-win': '仅 Windows，当前设备不支持安装',
'qjs-win': '仅 Windows，当前设备不支持安装',
'captcha-bypass-win': '仅 Windows，当前设备不支持安装',
'jar-win': '仅 Windows，当前设备不支持安装',
'jar-guard': '仅 Windows，当前设备不支持安装',
'nodejs-arm32': '当前设备架构（arm64-v8a）不受该插件支持（需要 armeabi-v7a）',
'py-arm32': '当前设备架构（arm64-v8a）不受该插件支持（需要 armeabi-v7a）',
'mpv-arm32': '当前设备架构（arm64-v8a）不受该插件支持（需要 armeabi-v7a）',
'ijk-arm32': '当前设备架构（arm64-v8a）不受该插件支持（需要 armeabi-v7a）',
'qjs-arm32': '当前设备架构（arm64-v8a）不受该插件支持（需要 armeabi-v7a）',
'filebrowser-arm32': '当前设备架构（arm64-v8a）不受该插件支持（需要 armeabi-v7a）',
};

/// 站点段划分（盘点同款）：FXP 按命名空间段（module 段除外）；
/// 原生按 type（live/source）或内容类别。
bool _isSiteEntry(MarketEntry e) {
if (e.isFxp) return fxpPluginNamespace(e.id)!= 'module';
return e.isLive ||
e.isSourceApp ||
const {
kMarketCategorySite,
kMarketCategoryBook,
kMarketCategoryAudio,
kMarketCategoryComic,
kMarketCategoryLive,
kMarketCategoryHiker,
kMarketCategoryIdj,
}.contains(e.category);
}

MarketCompatVerdict _of(MarketEntry e) => marketCompatOf(
e,
abiBlocked: e.abiBlockedOn(_processAbi),
appVersion: _appVersion,
platformKey: _platformKey,
processAbi: _processAbi,
);

void main() {
final raw =
File('test/arch3/fixtures/market_index_20261205.json')
.readAsStringSync();
final index = MarketIndex.parse(raw)!;
final visible = index.plugins.where((e) =>!e.delisted).toList();
final verdicts = {for (final e in visible) e.id: _of(e)};

group('索引快照全量复算（2026-12-05 盘点账）', () {
test('解析总数与丢弃台账：203 条全解析、丢弃 0', () {
expect(index.plugins, hasLength(203));
expect(index.drops, isEmpty);
expect(index.dropCount, 0);
});

test('下架 4 条逐条在账、可见 199', () {
expect(
index.plugins.where((e) => e.delisted).map((e) => e.id).toSet(),
{'py-legacy', 'bundle', 'iptv-ccsh', 'mtmanager'},
);
expect(visible, hasLength(199));
expect(index.visibleCount, 199);
});

test('站点段 146 条、红 0', () {
final sites = visible.where(_isSiteEntry).toList();
expect(sites, hasLength(146));
for (final e in sites) {
expect(verdicts[e.id]!.usable, isTrue, reason: '${e.id} 不应判红');
}
});

test('非站点段 53 条、红 15 逐条 id＋原因对平', () {
final nonsites = visible.where((e) =>!_isSiteEntry(e)).toList();
expect(nonsites, hasLength(53));
final reds = <String, String>{
for (final e in nonsites)
if (!verdicts[e.id]!.usable) e.id: verdicts[e.id]!.reason!,
};
expect(reds, _expectedReds);
});

test('cores 2 条双绿（指纹合桥）', () {
expect(index.cores, hasLength(2));
for (final c in index.cores) {
expect(c.fingerprint, _bridgeHash, reason: c.id);
final v = marketCoreCompatOf(
c,
bridgeHash: _bridgeHash,
platformKey: _platformKey,
processAbi: _processAbi,
);
expect(v.usable, isTrue, reason: '${c.id}：${v.reason}');
}
});
});
}
