/// Pure model for the Hongguo upstream sync: route-line parsing, protocol
/// constant extraction, whitelist validation, merge and restore rules.
///
/// This file is deliberately free of Flutter and package imports so the
/// whole rule set can be exercised by plain-Dart simulations. The rules
/// mirror the core-side re-validation in `rust/src/hongguo_upstream.rs`;
/// both sides validate independently and neither trusts the other.
///
/// Only public configuration *data* is consumed (endpoint hosts and the
/// protocol constants upstream publishes in its source trees). Parsing
/// and signing logic always stays in-tree.
library;

import 'dart:convert';

/// One route entry: an upstream endpoint host plus the path it was
/// published with. The path is a validation signal and bookkeeping only;
/// this shell's playback doors keep their compiled-in paths and consume
/// the host.
class HgRoute {
  final String id;
  final String host;
  final String path;

  const HgRoute(this.id, this.host, this.path);

  Map<String, dynamic> toJson() => {'id': id, 'host': host, 'path': path};

  @override
  bool operator ==(Object other) =>
      other is HgRoute && other.id == id && other.host == host && other.path == path;

  @override
  int get hashCode => Object.hash(id, host, path);

  @override
  String toString() => 'HgRoute($id, $host, $path)';
}

/// The syncable protocol constants. Every field is nullable: a missing or
/// invalid field simply never overrides the compiled baseline.
class HgProtocol {
  int? field21;
  String? flagsHex;
  String? versionCode;
  String? versionName;
  String? channel;
  String? deviceType;
  String? deviceBrand;
  String? osVersion;
  String? osApi;

  HgProtocol({
    this.field21,
    this.flagsHex,
    this.versionCode,
    this.versionName,
    this.channel,
    this.deviceType,
    this.deviceBrand,
    this.osVersion,
    this.osApi,
  });

  bool get isEmpty =>
      field21 == null &&
      flagsHex == null &&
      versionCode == null &&
      versionName == null &&
      channel == null &&
      deviceType == null &&
      deviceBrand == null &&
      osVersion == null &&
      osApi == null;

  Map<String, dynamic> toJson() => {
        if (field21 != null) 'field21': field21,
        if (flagsHex != null) 'flagsHex': flagsHex,
        if (versionCode != null) 'versionCode': versionCode,
        if (versionName != null) 'versionName': versionName,
        if (channel != null) 'channel': channel,
        if (deviceType != null) 'deviceType': deviceType,
        if (deviceBrand != null) 'deviceBrand': deviceBrand,
        if (osVersion != null) 'osVersion': osVersion,
        if (osApi != null) 'osApi': osApi,
      };

  static HgProtocol fromJson(Map<String, dynamic> json) => HgProtocol(
        field21: json['field21'] is num ? (json['field21'] as num).toInt() : null,
        flagsHex: json['flagsHex']?.toString(),
        versionCode: json['versionCode']?.toString(),
        versionName: json['versionName']?.toString(),
        channel: json['channel']?.toString(),
        deviceType: json['deviceType']?.toString(),
        deviceBrand: json['deviceBrand']?.toString(),
        osVersion: json['osVersion']?.toString(),
        osApi: json['osApi']?.toString(),
      );

  /// Per-field overlay: a non-null field of [other] wins.
  HgProtocol overlay(HgProtocol other) => HgProtocol(
        field21: other.field21 ?? field21,
        flagsHex: other.flagsHex ?? flagsHex,
        versionCode: other.versionCode ?? versionCode,
        versionName: other.versionName ?? versionName,
        channel: other.channel ?? channel,
        deviceType: other.deviceType ?? deviceType,
        deviceBrand: other.deviceBrand ?? deviceBrand,
        osVersion: other.osVersion ?? osVersion,
        osApi: other.osApi ?? osApi,
      );

  @override
  String toString() => 'HgProtocol(${toJson()})';
}

/// One full sync bundle: merged routes plus the effective protocol set.
class HgConfig {
  List<HgRoute> routes;
  HgProtocol protocol;

  HgConfig({List<HgRoute>? routes, HgProtocol? protocol})
      : routes = routes ?? <HgRoute>[],
        protocol = protocol ?? HgProtocol();

  bool get isEmpty => routes.isEmpty && protocol.isEmpty;

  Map<String, dynamic> toJson() => {
        'routes': routes.map((r) => r.toJson()).toList(),
        'protocol': protocol.toJson(),
      };

  String encode() => jsonEncode(toJson());
}

/// The routes.json line file: the primary line source, as designated.
const String kHongguoRoutesUrl = 'http://193.123.86.190:14888/TV/ck/routes.json';

/// Upstream source files the route endpoints are scraped from when the
/// line file does not answer (same files, three transports).
const List<String> kHongguoRouteSourceFiles = [
  'Amor5207/lvguo-core/main/core/src/config.rs',
  'OOIUa/hongguo-android/main/app/src/main/java/com/hongguo/api/playback/MobilePlayerV5.kt',
  'N3urda/hongguoTV/main/kotlin-tv/core/src/main/kotlin/com/hongguotv/core/MobilePlayback.kt',
];

/// Upstream source files the protocol constants are extracted from.
const List<String> kHongguoProtocolSourceFiles = [
  'N3urda/hongguoTV/main/kotlin-tv/core/src/main/kotlin/com/hongguotv/core/V5Constants.kt',
  'N3urda/hongguoTV/main/kotlin-tv/core/src/main/kotlin/com/hongguotv/core/VendorConstants.kt',
  'N3urda/hongguoTV/main/kotlin-tv/core/src/main/kotlin/com/hongguotv/core/Signer.kt',
];

/// Transports for the GitHub-hosted sources, in fallback order.
const List<String> kHongguoGitHubPrefixes = [
  'https://gh-proxy.com/https://raw.githubusercontent.com/',
  'https://gh-proxy.org/https://raw.githubusercontent.com/',
  'https://raw.githubusercontent.com/',
];

/// Built-in baseline routes. Synced routes are always merged with these:
/// a remote file can re-point a slot but can never delete the built-ins.
const List<HgRoute> kHongguoBuiltinRoutes = [
  HgRoute('a', 'api5-normal-sinfonlinea.fqnovel.com',
      '/reading/bookapi/video_tab/video_model/v1/'),
  HgRoute('b', 'api5-normal-sinfonlineb.fqnovel.com',
      '/reading/bookapi/video_tab/video_model/v1/'),
];

/// Proven-stale values (upstream evidence: the server answers the SDK
/// default field21 and the old flags word with HTTP 200 and an empty
/// body). They must never take effect, however fresh the source looks.
const int kHongguoStaleField21 = 312;
const String kHongguoStaleFlagsHex = '4480000000000000';

/// Failure-triggered refresh throttle: at most once per ten minutes.
const int kHongguoRefreshThrottleMs = 10 * 60 * 1000;

bool validField21(int value) =>
    value >= 200 && value <= 500 && value != kHongguoStaleField21;

final RegExp _hex16 = RegExp(r'^[0-9a-fA-F]{16}$');

bool validFlagsHex(String value) =>
    _hex16.hasMatch(value) && value.toLowerCase() != kHongguoStaleFlagsHex;

bool validVersionCode(String value) {
  if (!RegExp(r'^[0-9]{5}$').hasMatch(value)) return false;
  final n = int.parse(value);
  return n >= 74000 && n <= 79999;
}

bool validVersionName(String value) {
  final parts = value.split('.');
  if (parts.length != 4) return false;
  final nums = parts.map(int.tryParse).toList();
  if (nums.any((n) => n == null)) return false;
  return nums[0] == 7 && nums[1]! >= 4;
}

bool _validToken(String value, int min, int max) =>
    value.length >= min &&
    value.length <= max &&
    RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(value);

bool _validDigits(String value, int min, int max) =>
    value.length >= min &&
    value.length <= max &&
    RegExp(r'^[0-9]+$').hasMatch(value);

/// Drops every protocol field that fails its whitelist rule (flags are
/// normalised to lower case). Mirrors the core-side sanitizer.
HgProtocol sanitizeProtocol(HgProtocol p) => HgProtocol(
      field21: p.field21 != null && validField21(p.field21!) ? p.field21 : null,
      flagsHex: p.flagsHex != null && validFlagsHex(p.flagsHex!)
          ? p.flagsHex!.toLowerCase()
          : null,
      versionCode:
          p.versionCode != null && validVersionCode(p.versionCode!) ? p.versionCode : null,
      versionName:
          p.versionName != null && validVersionName(p.versionName!) ? p.versionName : null,
      channel: p.channel != null && _validToken(p.channel!, 2, 32) ? p.channel : null,
      deviceType:
          p.deviceType != null && _validToken(p.deviceType!, 3, 32) ? p.deviceType : null,
      deviceBrand:
          p.deviceBrand != null && _validToken(p.deviceBrand!, 2, 24) ? p.deviceBrand : null,
      osVersion:
          p.osVersion != null && _validDigits(p.osVersion!, 1, 2) ? p.osVersion : null,
      osApi: p.osApi != null && _validDigits(p.osApi!, 2, 2) ? p.osApi : null,
    );

/// Validates one route entry; returns the normalised entry or null.
HgRoute? validateRoute(String id, String host, String path) {
  final h = host.trim().toLowerCase();
  final p = path.trim();
  if (h.isEmpty || !h.endsWith('.fqnovel.com')) return null;
  if (!p.contains('video_tab/video_model')) return null;
  final rid = id.trim().isNotEmpty
      ? id.trim()
      : (h.contains('sinfonlinea') ? 'a' : 'upstream');
  return HgRoute(rid, h, p.startsWith('/') ? p : '/$p');
}

/// Merges synced routes with the built-in pair (built-ins always
/// survive), de-duplicated by host+path, capped at 8 entries.
List<HgRoute> mergeRoutes(List<HgRoute> synced) {
  final out = <HgRoute>[];
  for (final route in [...synced, ...kHongguoBuiltinRoutes]) {
    final clean = validateRoute(route.id, route.host, route.path);
    if (clean != null &&
        !out.any((r) => r.host == clean.host && r.path == clean.path)) {
      out.add(clean);
    }
    if (out.length >= 8) break;
  }
  return out;
}

final RegExp _endpointPattern =
    RegExp(r'''https://([A-Za-z0-9.\-]+)/(reading/bookapi/video_tab/video_model[^"'\s?]*)''');

/// Parses route entries out of a response body: the routes.json shapes
/// (`{routes:[...]}`, `{data:{routes:[...]}}`, a bare array) or, as a
/// text fallback, endpoint URLs scraped from an upstream source file.
List<HgRoute> parseRoutesFromBody(String body) {
  Object? decoded;
  try {
    decoded = jsonDecode(body.trim());
  } catch (_) {
    decoded = null;
  }
  final rawMaps = <Map<String, dynamic>>[];
  if (decoded is Map) {
    final list = decoded['routes'] ??
        (decoded['data'] is Map ? (decoded['data'] as Map)['routes'] : null);
    if (list is List) {
      for (final e in list) {
        if (e is Map) rawMaps.add(Map<String, dynamic>.from(e));
      }
    }
  } else if (decoded is List) {
    for (final e in decoded) {
      if (e is Map) rawMaps.add(Map<String, dynamic>.from(e));
    }
  }
  final out = <HgRoute>[];
  for (final m in rawMaps) {
    final route = validateRoute(
      m['id']?.toString() ?? '',
      m['host']?.toString() ?? '',
      m['path']?.toString() ?? '',
    );
    if (route != null) out.add(route);
  }
  if (out.isNotEmpty) return out;
  for (final match in _endpointPattern.allMatches(body)) {
    final route = validateRoute('', match.group(1)!, '/${match.group(2)}');
    if (route != null) out.add(route);
  }
  return out;
}

final RegExp _field21Pattern = RegExp(r'const\s+val\s+field21\s*=\s*(\d{1,4})');
final RegExp _flagsPattern =
    RegExp(r'val\s+flags\s*=\s*(?:ByteArray\s*\(\s*8\s*\)|hex\s*\(\s*"([0-9a-fA-F]{16})"\s*\))');

/// Extracts the protocol constants from upstream source text and applies
/// the whitelist per field: a missing or non-compliant value yields a
/// null field, never a guess.
HgProtocol extractProtocolConstants(String joinedText) {
  final out = HgProtocol();
  final f21 = _field21Pattern.firstMatch(joinedText);
  if (f21 != null) {
    final value = int.tryParse(f21.group(1)!);
    if (value != null && validField21(value)) out.field21 = value;
  }
  final flags = _flagsPattern.firstMatch(joinedText);
  if (flags != null) {
    final hexValue = flags.group(1);
    final value = hexValue == null ? '0000000000000000' : hexValue.toLowerCase();
    if (validFlagsHex(value)) out.flagsHex = value;
  }
  String? pair(String key) {
    final m = RegExp('"$key"\\s+to\\s+"([^"]*)"').firstMatch(joinedText);
    return m?.group(1);
  }

  final versionCode = pair('version_code');
  if (versionCode != null && validVersionCode(versionCode)) {
    out.versionCode = versionCode;
  }
  final versionName = pair('version_name');
  if (versionName != null && validVersionName(versionName)) {
    out.versionName = versionName;
  }
  final channel = pair('channel');
  if (channel != null && _validToken(channel, 2, 32)) out.channel = channel;
  final deviceType = pair('device_type');
  if (deviceType != null && _validToken(deviceType, 3, 32)) {
    out.deviceType = deviceType;
  }
  final deviceBrand = pair('device_brand');
  if (deviceBrand != null && _validToken(deviceBrand, 2, 24)) {
    out.deviceBrand = deviceBrand;
  }
  final osVersion = pair('os_version');
  if (osVersion != null && _validDigits(osVersion, 1, 2)) {
    out.osVersion = osVersion;
  }
  final osApi = pair('os_api');
  if (osApi != null && _validDigits(osApi, 2, 2)) out.osApi = osApi;
  return out;
}

/// Revalidates a persisted bundle before it is trusted again. Strict
/// fields (field21 / flags / version pair) poison the whole bundle when
/// malformed; a merely *stale* field21/flags value is dropped instead.
/// Persona fields are dropped one by one. Returns null when the bundle
/// must be discarded wholesale.
HgConfig? restoreConfig(String jsonText) {
  Object? decoded;
  try {
    decoded = jsonDecode(jsonText);
  } catch (_) {
    return null;
  }
  if (decoded is! Map) return null;
  final map = Map<String, dynamic>.from(decoded);
  final routesRaw = map['routes'];
  final routes = <HgRoute>[];
  if (routesRaw is List) {
    for (final e in routesRaw) {
      if (e is Map) {
        final m = Map<String, dynamic>.from(e);
        final route = validateRoute(
          m['id']?.toString() ?? '',
          m['host']?.toString() ?? '',
          m['path']?.toString() ?? '',
        );
        if (route != null) routes.add(route);
      }
    }
  }
  final protocolRaw = map['protocol'];
  var protocol = HgProtocol();
  if (protocolRaw is Map) {
    final p = HgProtocol.fromJson(Map<String, dynamic>.from(protocolRaw));
    if (p.field21 != null) {
      if (p.field21 == kHongguoStaleField21) {
        p.field21 = null;
      } else if (!validField21(p.field21!)) {
        return null;
      }
    }
    if (p.flagsHex != null) {
      if (p.flagsHex!.toLowerCase() == kHongguoStaleFlagsHex) {
        p.flagsHex = null;
      } else if (!_hex16.hasMatch(p.flagsHex!)) {
        return null;
      } else {
        p.flagsHex = p.flagsHex!.toLowerCase();
      }
    }
    if (p.versionCode != null && !validVersionCode(p.versionCode!)) return null;
    if (p.versionName != null && !validVersionName(p.versionName!)) return null;
    // Whatever survived the poison checks goes through the shared
    // sanitizer for the persona fields; the strict fields that reached
    // this line are valid by construction and survive it unchanged.
    protocol = sanitizeProtocol(p);
  }
  return HgConfig(routes: mergeRoutes(routes), protocol: protocol);
}

/// Merges a fresh sync result over the currently effective config:
/// fresh routes replace when non-empty; protocol fields overlay one by
/// one so a partial extraction never erases a known-good field.
HgConfig mergeConfigs(HgConfig current, HgConfig fresh) => HgConfig(
      routes: fresh.routes.isNotEmpty ? mergeRoutes(fresh.routes) : current.routes,
      protocol: current.protocol.overlay(fresh.protocol),
    );

/// Whether a playback-failure refresh may run now (10-minute throttle,
/// tracked independently per channel by the caller).
bool shouldRefreshOnFailure(int? lastRefreshMs, int nowMs) =>
    lastRefreshMs == null || nowMs - lastRefreshMs >= kHongguoRefreshThrottleMs;

/// Fetches one URL's body, or null on any failure. Injected so the tier
/// walk below runs identically in the app (HTTP) and in simulations.
typedef HgFetcher = Future<String?> Function(String url);

/// The line-channel tier walk: the routes.json file first, then the
/// upstream source files over the three GitHub transports in order. The
/// first tier that yields at least one valid route wins and is merged
/// with the built-ins; null means every tier failed and the caller keeps
/// whatever it already has.
Future<List<HgRoute>?> resolveRoutes(HgFetcher fetch) async {
  final direct = await fetch(kHongguoRoutesUrl);
  if (direct != null) {
    final routes = parseRoutesFromBody(direct);
    if (routes.isNotEmpty) return mergeRoutes(routes);
  }
  for (final prefix in kHongguoGitHubPrefixes) {
    for (final file in kHongguoRouteSourceFiles) {
      final body = await fetch('$prefix$file');
      if (body == null) continue;
      final routes = parseRoutesFromBody(body);
      if (routes.isNotEmpty) return mergeRoutes(routes);
    }
  }
  return null;
}

/// The protocol-channel tier walk: for each transport in order, fetch
/// the three constant-bearing files, join whatever arrived, and extract.
/// The first transport that yields at least one valid constant wins;
/// null means no transport produced anything usable.
Future<HgProtocol?> resolveProtocol(HgFetcher fetch) async {
  for (final prefix in kHongguoGitHubPrefixes) {
    final texts = <String>[];
    for (final file in kHongguoProtocolSourceFiles) {
      final body = await fetch('$prefix$file');
      if (body != null) texts.add(body);
    }
    if (texts.isEmpty) continue;
    final extracted = extractProtocolConstants(texts.join('\n'));
    if (!extracted.isEmpty) return extracted;
  }
  return null;
}
