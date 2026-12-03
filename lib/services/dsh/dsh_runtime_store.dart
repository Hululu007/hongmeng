import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';

import 'package:ds_player/utils/json_utils.dart';

import 'dsh_module_manager.dart';

/// DSH 运行时仓（鸿蒙 DSH 三档批）：本机引擎运行时（PRoot 根文件
/// 系统 + Node + DSH，约 1GB）的首启下载/校验/落位收口。
///
/// 下载口径（与 aisub 模型仓同法，仓内现行件）：dio 逐文件 Range
/// 续传——半成品落 `.part`，重下带 Range 头从断点续，服务端不认
/// Range（回 200）则整文件重下；下完先核大小（清单钉了的话）再
/// 核 sha256（清单必钉，空 sha 不许落位），全过才改名落位。进度
/// 快照与市场下载共用 DownloadProgressState + XP 弹窗（页面层
/// 接线）。取消 = CancelToken 真断，.part 保留供续传。
///
/// 落位形态：整包落 runtime/bundle/；包为 .zip 时壳侧顺手流式
/// 解到 runtime/rootfs/（仓内 ZipDecoder 流式路径，备份恢复同
/// 款）；**权限位与符号链接壳侧不处理**——zip 解出的只是普通
/// 文件，exec 位/链接由引擎环境内的安装器（模块包 engine/
/// install.sh）在 PRoot 里按包内清单修复，那里才有 chmod/ln。
/// 解包完成写落位标记（管理器 runtimeMarkerFile），阶段经管理器
/// 状态机推进（downloading → verifying → unpacking → ready；
/// 失败进 failed 带中文原因，取消回落 envMissing/ready）。
class DshRuntimeStore {
  DshRuntimeStore(this._manager);

  final DshModuleManager _manager;

  static final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(minutes: 30),
    ),
  );

  /// 运行时整包落位文件（runtime/bundle/<清单文件名>）。
  File get _bundleFile {
    final spec = _manager.descriptor.value?.runtime;
    final name = (spec != null && spec.file.isNotEmpty)
        ? spec.file
        : 'dsh-runtime.zip';
    return File('${_manager.runtimeDir.path}/bundle/$name');
  }

  /// 运行时解包根（runtime/rootfs；仅 .zip 包由壳侧解）。
  Directory get _rootfsDir => Directory('${_manager.runtimeDir.path}/rootfs');

  /// 下载并落位运行时（进度回调 (received, total)，total 未知为
  /// -1）。清单未备齐（地址/sha 缺）抛 [DshRuntimeException]；
  /// 网络/取消抛 DioException（取消时 type=cancel，页面据此静默）。
  Future<void> download({
    required void Function(int received, int total) onProgress,
    required CancelToken cancelToken,
  }) async {
    final spec = _manager.descriptor.value?.runtime;
    if (spec == null || spec.file.isEmpty) {
      throw DshRuntimeException('模块清单里没有运行时条目，无法下载');
    }
    if (!spec.sourceReady) {
      throw DshRuntimeException('运行时下载源尚未备齐（发布侧待回填地址与校验），暂时不能下载');
    }
    await _manager.runtimeDir.create(recursive: true);
    await _bundleFile.parent.create(recursive: true);
    _manager.setPhase(DshEnginePhase.downloading);
    try {
      await _downloadFile(
        spec,
        cancelToken: cancelToken,
        onProgress: onProgress,
      );
      _manager.setPhase(DshEnginePhase.verifying);
      await _verifyLanded(spec);
      if (spec.file.toLowerCase().endsWith('.zip')) {
        _manager.setPhase(DshEnginePhase.unpacking);
        await _extractZip(_bundleFile, _rootfsDir);
      }
      await _writeMarker(spec);
      _manager.setPhase(DshEnginePhase.ready);
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) {
        _manager.setPhase(
          _manager.runtimeInstalled
              ? DshEnginePhase.ready
              : DshEnginePhase.envMissing,
        );
      } else {
        _manager.setPhase(
          DshEnginePhase.failed,
          error: '运行时下载失败：网络不通或服务不可达，可重试续传',
        );
      }
      rethrow;
    } on DshRuntimeException catch (e) {
      _manager.setPhase(DshEnginePhase.failed, error: e.message);
      rethrow;
    } catch (_) {
      _manager.setPhase(DshEnginePhase.failed, error: '运行时安装失败，请稍后重试');
      throw DshRuntimeException('运行时安装失败，请稍后重试');
    }
  }

  /// 单文件下载：Range 续传（与 AiSubModelStore._downloadFile
  /// 同法）；校验在 [_verifyLanded] 统一做（下满先不改名，验过
  /// 才把 .part 改成正名——坏文件不进 bundle 目录正名位）。
  Future<void> _downloadFile(
    DshRuntimeSpec spec, {
    required CancelToken cancelToken,
    required void Function(int received, int total) onProgress,
  }) async {
    final target = _bundleFile;
    final part = File('${target.path}.part');
    final size = spec.sizeBytes;
    var resumeFrom = 0;
    if (await part.exists()) {
      resumeFrom = await part.length();
      if (size != null && resumeFrom > size) {
        await part.delete();
        resumeFrom = 0;
      }
      if (size != null && resumeFrom == size) {
        onProgress(resumeFrom, size);
        return; // 已下满，交校验段处理 .part。
      }
    }
    final sink = part.openWrite(
      mode: resumeFrom > 0 ? FileMode.append : FileMode.write,
    );
    var received = resumeFrom;
    try {
      final response = await _dio.get<ResponseBody>(
        spec.url,
        cancelToken: cancelToken,
        options: Options(
          responseType: ResponseType.stream,
          headers: resumeFrom > 0 ? {'range': 'bytes=$resumeFrom-'} : null,
          validateStatus: (s) => s != null && (s == 200 || s == 206),
        ),
      );
      final body = response.data!;
      final headerLength =
          int.tryParse(response.headers.value('content-length') ?? '') ?? -1;
      final total = size ?? (headerLength > 0 ? resumeFrom + headerLength : -1);
      if (resumeFrom > 0 && response.statusCode == 200) {
        await sink.close();
        received = 0;
        final rewrite = part.openWrite(mode: FileMode.write);
        await _pump(body.stream, rewrite, (n) {
          received += n;
          onProgress(received, total);
        });
      } else {
        await _pump(body.stream, sink, (n) {
          received += n;
          onProgress(received, total);
        });
      }
    } catch (_) {
      try {
        await sink.close();
      } catch (_) {}
      rethrow;
    }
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

  /// 落位前校验：.part 大小（钉了的话）+ sha256（必钉）双核，
  /// 全过改名正位；不过删 .part 并抛中文原因（不留坏包冒充）。
  Future<void> _verifyLanded(DshRuntimeSpec spec) async {
    final target = _bundleFile;
    final part = File('${target.path}.part');
    final landed = await part.exists() ? part : target;
    if (!await landed.exists()) {
      throw DshRuntimeException('运行时包没有下载下来，请重试');
    }
    final size = spec.sizeBytes;
    if (size != null && await landed.length() != size) {
      if (landed.path == part.path) await part.delete();
      throw DshRuntimeException('运行时包大小对不上（下载不完整），已删除，请重试');
    }
    final digest = await sha256.bind(landed.openRead()).first;
    if (digest.toString() != spec.sha256.toLowerCase()) {
      if (landed.path == part.path) await part.delete();
      throw DshRuntimeException('运行时包校验失败（sha256 不符），已删除，请重试');
    }
    if (landed.path == part.path) {
      if (await target.exists()) await target.delete();
      await part.rename(target.path);
    }
  }

  /// zip 流式解包（备份恢复同款 ZipDecoder 流式路径）：条目名
  /// 穿越（.. / 绝对路径）整包判失败——运行时包是可执行内容，
  /// 不许写出目标根之外。只落普通文件条目（链接/权限由环境内
  /// 安装器修复，见类注释）。
  Future<void> _extractZip(File zipFile, Directory outDir) async {
    if (await outDir.exists()) await outDir.delete(recursive: true);
    await outDir.create(recursive: true);
    final stream = InputFileStream(zipFile.path);
    try {
      final archive = ZipDecoder().decodeStream(stream);
      for (final f in archive) {
        if (!f.isFile) continue;
        final name = f.name.replaceAll('\\', '/');
        final segs = name.split('/').where((s) => s.isNotEmpty).toList();
        if (segs.isEmpty || segs.contains('..') || name.startsWith('/')) {
          throw DshRuntimeException('运行时包里有不合法的路径：${f.name}，已中止安装');
        }
        final dest = File('${outDir.path}/${segs.join('/')}');
        await dest.parent.create(recursive: true);
        await dest.writeAsBytes(f.content);
      }
    } finally {
      await stream.close();
    }
  }

  /// 落位标记（管理器据此判环境就位）：版本/校验/文件名三件。
  Future<void> _writeMarker(DshRuntimeSpec spec) async {
    final marker = File(
      '${_manager.runtimeDir.path}/${DshModuleManager.runtimeMarkerFile}',
    );
    await marker.writeAsString(
      JsonUtils.encode({
        'version': spec.version,
        'sha256': spec.sha256.toLowerCase(),
        'file': spec.file,
      }),
      flush: true,
    );
  }

  /// 删除运行时（整包 + 解包根 + 标记）：阶段回 envMissing。
  /// 引擎数据（DSH_HOME/配置档）不在此列——那是管理器的重置/
  /// 清除口径。
  Future<void> deleteRuntime() async {
    if (await _manager.runtimeDir.exists()) {
      await _manager.runtimeDir.delete(recursive: true);
    }
    _manager.setPhase(DshEnginePhase.envMissing);
  }
}

/// 运行时下载/校验异常（中文原因，页面 toast 直显）。
class DshRuntimeException implements Exception {
  DshRuntimeException(this.message);
  final String message;
  @override
  String toString() => message;
}
