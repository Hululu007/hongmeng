import 'dart:async' show unawaited;

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart'
    show AppLifecycleState, WidgetsBinding, WidgetsBindingObserver;

import 'package:ds_player/utils/json_utils.dart';
import 'package:ds_player/utils/storage.dart';
import 'package:ds_player/utils/storage_key.dart';

import 'hiker_rule.dart';
import 'hiker_store.dart';
import 'hiker_token.dart';

/// 海阔口令剪切板全局弹窗服务（多源合映海阔对齐批·件6，用户追加
/// 定版共享规格）：不限页面——App 在前台时检测到剪贴板有海
/// 阔口令就弹导入确认窗。触发面 = 冷启首帧后一次 + 每次回
/// 前台 resumed 一次（Android 只许前台读剪贴板，时机天然与
/// 「在前台」同界）+ 选站弹层打开顺手查一次；不做前台轮询。
/// 呈现经 [presentCandidates] 回调（main 装配段绑到弹窗组），
/// 本服务不依赖页面层。
///
/// 护栏三条：
/// ① 同一内容只弹一次——剪贴板全文 sha1 摘要落 setting 账
///    （[SettingBoxKey.hikerClipboardSeenDigest]），**先落账
///    再弹窗**，导入/取消/关窗都不再弹；
/// ② 自家复制不回弹——分享口令出口在写剪贴板之前先经
///    [markSelfCopied] 把所写文本摘要记进同一本 seen 账；
/// ③ 已导入不重复弹——弹窗前把候选离线解码出规则，与
///    HikerStore 现账对位：全部规则 id 在册且落盘原文逐字
///    一致才整批跳过；同 id 异内容（新版规则）不算已导入、
///    照常弹（防更新口令被护栏吞掉）。
/// 检测全程静默失败：读不到/解不出就不弹、不报错。
class HikerClipboardService with WidgetsBindingObserver {
  HikerClipboardService._();

  static final HikerClipboardService instance = HikerClipboardService._();

  /// 候选呈现回调（main 装配段绑定；未绑定时只检测不弹）。
  Future<void> Function(List<HikerTokenCandidate> candidates)?
      presentCandidates;

  bool _registered = false;
  bool _checking = false;
  bool _presenting = false;

  /// 装配注册（main 启动段调一次）：挂生命周期观察 + 冷启
  /// 首帧后查一次。
  void register() {
    if (_registered) return;
    _registered = true;
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => checkNow());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(checkNow());
    }
  }

  /// 护栏②的记账口：一切「往剪贴板写海阔口令」的出口在
  /// Clipboard.setData **之前**调（写前记账，防回前台竞态）。
  static Future<void> markSelfCopied(String text) async {
    try {
      await GStorage.setting.put(
        SettingBoxKey.hikerClipboardSeenDigest,
        HikerToken.digestOf(text),
      );
    } catch (_) {
      // 记账失败最多是下次多弹一次，不打断分享本身
    }
  }

  /// 检测一次（冷启/回前台/选站弹层打开共用；单飞防叠弹）。
  Future<void> checkNow() async {
    if (_checking || _presenting) return;
    final present = presentCandidates;
    if (present == null) return;
    _checking = true;
    try {
      String text;
      try {
        final ClipboardData? data =
            await Clipboard.getData(Clipboard.kTextPlain);
        text = data?.text?.trim() ?? '';
      } catch (_) {
        return;
      }
      if (text.isEmpty) return;
      final digest = HikerToken.digestOf(text);
      String? seen;
      try {
        seen = GStorage.setting
            .get(SettingBoxKey.hikerClipboardSeenDigest)
            ?.toString();
      } catch (_) {
        // 读账失败按未见过处理（最多多弹一次）
      }
      if (seen == digest) return; // 护栏①
      final candidates = HikerTokenScan.extract(text);
      if (candidates.isEmpty) return;
      // 先落摘要再弹窗：无论导入、取消还是关窗，本内容永不再弹
      try {
        await GStorage.setting.put(
          SettingBoxKey.hikerClipboardSeenDigest,
          digest,
        );
      } catch (_) {
        // 落账失败不阻断本次弹窗
      }
      if (await _allAlreadyImported(candidates)) return; // 护栏③
      _presenting = true;
      try {
        await present(candidates);
      } catch (_) {
        // 呈现失败静默（摘要已落账，不会反复打扰）
      } finally {
        _presenting = false;
      }
    } finally {
      _checking = false;
    }
  }

  /// 护栏③判定：全部候选解出的每条规则都已在账且落盘原文
  /// 逐字一致 → true。云短码离线解不出 → false（照常弹，
  /// 导入时才联网取回）。
  Future<bool> _allAlreadyImported(
    List<HikerTokenCandidate> candidates,
  ) async {
    for (final candidate in candidates) {
      List<Map<String, dynamic>> maps;
      try {
        maps = HikerToken.decodeTokenToRuleMaps(candidate.text);
      } catch (_) {
        return false;
      }
      if (maps.isEmpty) return false;
      for (final map in maps) {
        final id = hikerRuleIdFor(
          map['title']?.toString() ?? '',
          map['url']?.toString() ?? '',
        );
        final identical = await HikerStore.instance.hasRuleIdentical(
          id,
          JsonUtils.encode(map),
        );
        if (!identical) return false;
      }
    }
    return true;
  }
}
