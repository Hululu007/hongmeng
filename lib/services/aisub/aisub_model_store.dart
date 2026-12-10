import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';

import 'aisub_model_catalog.dart';
import 'aisub_module_manager.dart';

/// 识别模型仓（多源合映 aisub 批）：按语种下载/校验/删除的收口。
///
/// 下载口径（用户口径：XP 式进度、SHA 校验、断点续传走仓内现行
/// 件）：进度快照与市场下载共用 DownloadProgressState + XP 弹窗
/// （页面层接线）；传输在本仓以 dio 实现**逐文件 Range 续传**
/// （市场包下载本身是整包 dio.download 无续传，模型动辄一两百
/// MB、必须能断点续——本仓按同一 CancelToken/进度口径补齐）：
/// 半成品落 `<name>.part`，重下时带 Range 头从断点续，服务端不
/// 支持 Range（回 200）则整文件重下；下完先核大小（目录钉了的
/// 话）再核 sha256（钉了的话），全过才改名落位——坏文件不进
/// 模型目录。取消 = CancelToken 真断，.part 保留供续传。
class AiSubModelStore {
  AiSubModelStore(this._manager);

  final AisubModuleManager _manager;

  static final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(minutes: 10),
    ),
  );

  /// 模型是否已完整下载（全部文件在位且大小合目录钉数；sha 不
  /// 在每次判定重算——下载落位时已验，判定只核大小防截断）。
  bool isInstalled(AiSubModelEntry entry) {
    final dir = _manager.modelDir(entry.code);
    for (final f in entry.files) {
      final file = File('${dir.path}/${f.name}');
      if (!file.existsSync()) return false;
      final size = f.sizeBytes;
      if (size != null && file.lengthSync() != size) return false;
    }
    return true;
  }

  /// 已下载体积（字节；未下为 0，含 .part 半成品不计）。
  int installedBytes(AiSubModelEntry entry) {
    final dir = _manager.modelDir(entry.code);
    var sum = 0;
    for (final f in entry.files) {
      final file = File('${dir.path}/${f.name}');
      if (file.existsSync()) sum += file.lengthSync();
    }
    return sum;
  }

  /// 下载整个模型（逐文件串行，进度按全模型总量累计回调）。
  /// [onProgress] (received, total)：total = 目录总字节（未知为
  /// -1）。取消抛 DioException(cancel)，校验不过抛
  /// [AiSubModelException]（中文原因）。
  Future<void> download(
    AiSubModelEntry entry, {
    required void Function(int received, int total) onProgress,
    required CancelToken cancelToken,
  }) async {
    final dir = _manager.modelDir(entry.code);
    await dir.create(recursive: true);
    final total = entry.totalBytes ?? -1;
    var doneBytes = 0;
    for (final f in entry.files) {
      final target = File('${dir.path}/${f.name}');
      if (await _fileOk(target, f)) {
        doneBytes += f.sizeBytes ?? await target.length();
        onProgress(doneBytes, total);
        continue;
      }
      await _downloadFile(
        entry.fileUrl(f),
        target,
        f,
        cancelToken: cancelToken,
        onProgress: (received) => onProgress(doneBytes + received, total),
      );
      doneBytes += f.sizeBytes ?? await target.length();
      onProgress(doneBytes, total);
    }
  }

  /// 单文件下载：Range 续传 + 落位前大小/sha 双核。
  Future<void> _downloadFile(
    String url,
    File target,
    AiSubModelFile spec, {
    required CancelToken cancelToken,
    required void Function(int received) onProgress,
  }) async {
    final part = File('${target.path}.part');
    var resumeFrom = 0;
    if (await part.exists()) {
      resumeFrom = await part.length();
      // 半成品比目标还大 = 脏数据，弃掉重下。
      final size = spec.sizeBytes;
      if (size != null && resumeFrom > size) {
        await part.delete();
        resumeFrom = 0;
      }
      if (size != null && resumeFrom == size) {
        // 已下满只差落位：直接走校验改名。
        await _verifyAndLand(part, target, spec);
        onProgress(resumeFrom);
        return;
      }
    }
    final sink = part.openWrite(
      mode: resumeFrom > 0 ? FileMode.append : FileMode.write,
    );
    var received = resumeFrom;
    try {
      final response = await _dio.get<ResponseBody>(
        url,
        cancelToken: cancelToken,
        options: Options(
          responseType: ResponseType.stream,
          headers: resumeFrom > 0 ? {'range': 'bytes=$resumeFrom-'} : null,
          validateStatus: (s) => s != null && (s == 200 || s == 206),
        ),
      );
      final body = response.data!;
      // 请求了续传却回 200 = 服务端没认 Range：已落的半成品作废
      // 重写（sink 已按 append 打开——关掉重开 write 模式）。
      if (resumeFrom > 0 && response.statusCode == 200) {
        await sink.close();
        received = 0;
        final rewrite = part.openWrite(mode: FileMode.write);
        await _pump(body.stream, rewrite, (n) {
          received += n;
          onProgress(received);
        });
      } else {
        await _pump(body.stream, sink, (n) {
          received += n;
          onProgress(received);
        });
      }
    } catch (_) {
      try {
        await sink.close();
      } catch (_) {}
      rethrow;
    }
    await _verifyAndLand(part, target, spec);
  }

  Future<void> _pump(
    Stream<List<int>> stream,
    IOSink sink,
    void Function(int chunkBytes) onChunk,
  ) async {
    await for (final chunk in stream) {
      sink.add(chunk);
      onChunk(chunk.length);
    }
    await sink.flush();
    await sink.close();
  }

  /// 已落盘文件是否合规格（大小 + sha 都合才算数）。
  Future<bool> _fileOk(File file, AiSubModelFile spec) async {
    if (!await file.exists()) return false;
    final size = spec.sizeBytes;
    if (size != null && await file.length() != size) return false;
    final sha = spec.sha256;
    if (sha != null) {
      final digest = await sha256.bind(file.openRead()).first;
      if (digest.toString() != sha.toLowerCase()) return false;
    }
    return true;
  }

  /// 半成品校验后改名落位；校验不过删半成品并抛中文原因。
  Future<void> _verifyAndLand(
    File part,
    File target,
    AiSubModelFile spec,
  ) async {
    final size = spec.sizeBytes;
    if (size != null && await part.length() != size) {
      await part.delete();
      throw AiSubModelException(
          '模型文件「${spec.name}」大小对不上（下载不完整），已删除，请重试');
    }
    final sha = spec.sha256;
    if (sha != null) {
      final digest = await sha256.bind(part.openRead()).first;
      if (digest.toString() != sha.toLowerCase()) {
        await part.delete();
        throw AiSubModelException(
            '模型文件「${spec.name}」校验失败（sha256 不符），已删除，请重试');
      }
    }
    if (await target.exists()) await target.delete();
    await part.rename(target.path);
  }

  /// 删除一个模型（含半成品）。
  Future<void> delete(AiSubModelEntry entry) async {
    final dir = _manager.modelDir(entry.code);
    if (await dir.exists()) await dir.delete(recursive: true);
  }

  /// 清除全部模型。
  Future<void> clearAll() async {
    final root = _manager.modelsRoot;
    if (await root.exists()) await root.delete(recursive: true);
  }
}

/// 模型下载/校验异常（中文原因，页面 toast 直显）。
class AiSubModelException implements Exception {
  AiSubModelException(this.message);
  final String message;
  @override
  String toString() => message;
}
