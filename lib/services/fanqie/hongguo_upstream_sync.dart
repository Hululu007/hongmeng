/// App-layer driver for the Hongguo upstream sync (routes + protocol
/// constants). All rules live in the pure model
/// ([hongguo_upstream.dart]); this service only owns I/O: the HTTP
/// fetcher, the on-disk cache, the per-channel throttles, and pushing the
/// effective bundle into the Rust core.
///
/// Behaviour contract:
/// - Startup installs the last persisted bundle (re-validated first);
///   with nothing usable cached it refreshes once, opportunistically.
/// - Normal playback never touches the network. A refresh runs only
///   after a playback failure, at most once per ten minutes per channel.
/// - Every failure is silent: the last known-good configuration (or the
///   core's compiled-in baselines) stays in force, and nothing about the
///   sync is ever surfaced in the UI.
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../utils/storage.dart';
import 'api_client.dart';
import 'hongguo_upstream.dart';

class HongguoUpstreamSync {
  HongguoUpstreamSync._();

  static final HongguoUpstreamSync instance = HongguoUpstreamSync._();

  static const String _configKey = 'hongguoUpstreamConfig';
  static const String _routesRefreshKey = 'hongguoUpstreamRoutesRefreshedAt';
  static const String _protocolRefreshKey =
      'hongguoUpstreamProtocolRefreshedAt';

  static const Duration _timeout = Duration(seconds: 8);

  HgConfig _current = HgConfig();
  bool _refreshing = false;

  Future<String?> _fetch(String url) async {
    try {
      final response = await http
          .get(
            Uri.parse(url),
            headers: const {'User-Agent': 'hongmeng-route-sync/1.0'},
          )
          .timeout(_timeout);
      if (response.statusCode != 200) return null;
      return utf8.decode(response.bodyBytes);
    } catch (_) {
      return null;
    }
  }

  /// Startup entry: re-validate and install the persisted bundle; when
  /// nothing usable is cached, refresh once (the refresh-if-stale path).
  Future<void> installCached() async {
    try {
      final raw = GStorage.setting.get(_configKey);
      if (raw is String && raw.isNotEmpty) {
        final restored = restoreConfig(raw);
        if (restored != null && !restored.isEmpty) {
          _current = restored;
          await _push();
          return;
        }
      }
      await _refresh();
    } catch (_) {
      // Best-effort: the core keeps its compiled-in baselines.
    }
  }

  /// Playback-failure entry (wired from the drama session): refreshes
  /// whichever channels are outside their ten-minute throttle window.
  void onPlaybackFailure() {
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    _refreshing = true;
    try {
      final now = DateTime.now().millisecondsSinceEpoch;
      var next = _current;
      var changed = false;
      var attempted = false;

      final lastRoutes = GStorage.setting.get(_routesRefreshKey);
      if (shouldRefreshOnFailure(lastRoutes is int ? lastRoutes : null, now)) {
        attempted = true;
        final routes = await resolveRoutes(_fetch);
        await GStorage.setting.put(_routesRefreshKey, now);
        if (routes != null) {
          next = mergeConfigs(next, HgConfig(routes: routes));
          changed = true;
        }
      }

      final lastProtocol = GStorage.setting.get(_protocolRefreshKey);
      if (shouldRefreshOnFailure(
          lastProtocol is int ? lastProtocol : null, now)) {
        attempted = true;
        final protocol = await resolveProtocol(_fetch);
        await GStorage.setting.put(_protocolRefreshKey, now);
        if (protocol != null) {
          next = mergeConfigs(next, HgConfig(protocol: protocol));
          changed = true;
        }
      }

      if (changed) {
        _current = next;
        await GStorage.setting.put(_configKey, next.encode());
      }
      // Re-push even when nothing changed: if the core restarted since
      // the last push, this restores its overrides from the cached set.
      if (attempted && !_current.isEmpty) await _push();
    } catch (_) {
      // Silent by design: the last known-good configuration stays.
    } finally {
      _refreshing = false;
    }
  }

  Future<void> _push() async {
    try {
      await ApiClient.instance.hongguoUpstreamSet(_current.encode());
    } catch (_) {
      // Core not up yet or rejected the bundle: the next install /
      // failure-triggered refresh pushes again.
    }
  }
}
