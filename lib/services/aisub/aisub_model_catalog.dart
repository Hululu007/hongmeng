/// AI 实时字幕识别模型目录（多源合映 aisub 批，P0 选型定版）。
///
/// 选型结论（2026-12-02 核数，来源见 REPORT_AISUB.md）：
/// - 运行时 = sherpa-onnx 流式识别（Apache-2.0），版本钉 1.13.4
///   （与参考产品 TV-AutoBuild 用的 sherpa-onnx-v1.13.4 同版）；
///   原生件走模块包（c-api + onnxruntime 两件 ≈25MB 级），不进主包。
/// - 模型路线定版 = **分语种流式模型**（不用 Whisper 系）：流式
///   transducer 是真流式（分片出字、延迟低）、按语种单独下载合
///   「用到才装」；Whisper 在 sherpa-onnx 里只有离线形态，直播要
///   靠滑窗硬凑、延迟与算力都吃亏——只作「某语种无流式模型时」
///   的后备路线登记，本批不实现。
/// - 下载源 = Hugging Face 官方仓库（csukuangfj/*），逐文件下
///   （resolve/main/<file>），LFS 文件的 sha256 = HF 公布的 LFS
///   oid，本目录逐文件钉死（下载器强制校验）；非 LFS 小文件
///   （tokens.txt）HF 不公布 sha256，只钉字节数。
///
/// 文件名/字节数/sha256 均以 HF tree API 在 2026-12-02 实拉为准
/// （en 与 zh-en 两条全量核数；multi 条逐文件 sha 待打包期以同法
/// 回填，见 provisional 标记）。

/// 模型的一个文件（下载/校验/装配三用）。
class AiSubModelFile {
  const AiSubModelFile({
    required this.name,
    this.sizeBytes,
    this.sha256,
  });

  /// 仓库内文件名（同时是落盘文件名）。
  final String name;

  /// 字节数（HF 公布值；未知为 null，校验时跳过大小核对）。
  final int? sizeBytes;

  /// sha256（HF LFS oid；非 LFS 文件为 null，只核大小）。
  final String? sha256;
}

/// 一个可下载的流式识别模型（= 语种选项）。
class AiSubModelEntry {
  const AiSubModelEntry({
    required this.code,
    required this.title,
    required this.langsLabel,
    required this.repo,
    required this.encoder,
    required this.decoder,
    required this.joiner,
    required this.tokens,
    required this.modelingUnit,
    this.bpeVocab = '',
    required this.files,
    this.provisional = false,
  });

  /// 模型 code（同时是落盘目录名与 langPref 的取值）。
  final String code;

  /// 展示名（如「英语」）。
  final String title;

  /// 覆盖语种自述（如「英语」/「中文＋英语」/「中英日俄等 8 语种」）。
  final String langsLabel;

  /// HF 仓库（owner/name）。
  final String repo;

  /// transducer 三件套与 tokens 的文件名（引擎装配用）。
  final String encoder;
  final String decoder;
  final String joiner;
  final String tokens;

  /// 建模单元（sherpa model_config.modeling_unit：'bpe' /
  /// 'cjkchar+bpe'）。
  final String modelingUnit;

  /// bpe 词表文件名（modeling_unit 含 bpe 时必备；空 = 不用）。
  final String bpeVocab;

  /// 全部要下载的文件（= 三件套 + tokens + bpeVocab）。
  final List<AiSubModelFile> files;

  /// 清单未全量核数标记（multi 条：文件名据 HF 仓库页核对、逐
  /// 文件 sha 待打包期回填；下载器对未钉 sha 的文件只核大小，
  /// 大小也未知的只核存在——页面与报告如实标注）。
  final bool provisional;

  /// 下载总量（字节；任一文件未知则为 null，页面显示「约」数时
  /// 用已核条目的 totalBytesExact 兜底文案另行处理）。
  int? get totalBytes {
    var sum = 0;
    for (final f in files) {
      final s = f.sizeBytes;
      if (s == null) return null;
      sum += s;
    }
    return sum;
  }

  /// 下载地址（HF resolve 直链）。
  String fileUrl(AiSubModelFile file) =>
      'https://huggingface.co/$repo/resolve/main/${file.name}';
}

/// 模型目录（顺序即页面展示序：英语 → 中英双语 → 多语种）。
const List<AiSubModelEntry> aiSubModelCatalog = [
  AiSubModelEntry(
    code: 'en',
    title: '英语',
    langsLabel: '英语',
    repo: 'csukuangfj/sherpa-onnx-streaming-zipformer-en-2023-06-26',
    encoder: 'encoder-epoch-99-avg-1-chunk-16-left-128.int8.onnx',
    decoder: 'decoder-epoch-99-avg-1-chunk-16-left-128.int8.onnx',
    joiner: 'joiner-epoch-99-avg-1-chunk-16-left-128.int8.onnx',
    tokens: 'tokens.txt',
    modelingUnit: 'bpe',
    bpeVocab: 'bpe.model',
    files: [
      AiSubModelFile(
        name: 'encoder-epoch-99-avg-1-chunk-16-left-128.int8.onnx',
        sizeBytes: 71083163,
        sha256:
            '563fde436d16cf7607cf408cd6b30909819d03162652ef389c2450ced3f45ac1',
      ),
      AiSubModelFile(
        name: 'decoder-epoch-99-avg-1-chunk-16-left-128.int8.onnx',
        sizeBytes: 1307236,
        sha256:
            '98da299f471e38bb4e1a8df579b8cc9122d6039576a77e357b3c60f17dd83b02',
      ),
      AiSubModelFile(
        name: 'joiner-epoch-99-avg-1-chunk-16-left-128.int8.onnx',
        sizeBytes: 259335,
        sha256:
            'd944208d660d67c8d72cd2acaeac971fa5ceb8c80e76c1968148846fedd6e297',
      ),
      AiSubModelFile(name: 'tokens.txt', sizeBytes: 5048),
      AiSubModelFile(
        name: 'bpe.model',
        sizeBytes: 244865,
        sha256:
            'c53433de083c4a6ad12d034550ef22de68cec62c4f58932a7b6b8b2f1e743fa5',
      ),
    ],
  ),
  AiSubModelEntry(
    code: 'zh-en',
    title: '中英双语',
    langsLabel: '中文＋英语',
    repo: 'csukuangfj/sherpa-onnx-streaming-zipformer-bilingual-zh-en-2023-02-20',
    encoder: 'encoder-epoch-99-avg-1.int8.onnx',
    decoder: 'decoder-epoch-99-avg-1.int8.onnx',
    joiner: 'joiner-epoch-99-avg-1.int8.onnx',
    tokens: 'tokens.txt',
    modelingUnit: 'cjkchar+bpe',
    bpeVocab: 'bpe.model',
    files: [
      AiSubModelFile(
        name: 'encoder-epoch-99-avg-1.int8.onnx',
        sizeBytes: 181895032,
        sha256:
            '8fa764187a261844f859d7143ebaa563af5d10adfece4c18a8f414c88cba2a9b',
      ),
      AiSubModelFile(
        name: 'decoder-epoch-99-avg-1.int8.onnx',
        sizeBytes: 13091040,
        sha256:
            '1a70c593d71e53f023f5f55b0b4cfff5055abb786ee3992e5f63dc2e273cc4fa',
      ),
      AiSubModelFile(
        name: 'joiner-epoch-99-avg-1.int8.onnx',
        sizeBytes: 3228404,
        sha256:
            '1ed689c5ed19dbaa725d9d191bb4822b5f4855a39e1ffd28cbc1f340d25b2ee0',
      ),
      AiSubModelFile(name: 'tokens.txt', sizeBytes: 56317),
      AiSubModelFile(
        name: 'bpe.model',
        sizeBytes: 244836,
        sha256:
            'bcae393dbc5611be5ffa4c7ae0841558978a5a4f484008cb9dff3a2cc97ebe01',
      ),
    ],
  ),
  AiSubModelEntry(
    code: 'multi',
    title: '多语种',
    langsLabel: '中英日俄等 8 语种',
    repo:
        'csukuangfj/sherpa-onnx-streaming-zipformer-ar_en_id_ja_ru_th_vi_zh-2025-02-10',
    encoder: 'encoder-epoch-75-avg-11-chunk-16-left-128.int8.onnx',
    decoder: 'decoder-epoch-75-avg-11-chunk-16-left-128.onnx',
    joiner: 'joiner-epoch-75-avg-11-chunk-16-left-128.int8.onnx',
    tokens: 'tokens.txt',
    modelingUnit: 'bpe',
    bpeVocab: 'bpe.model',
    provisional: true,
    files: [
      AiSubModelFile(
        name: 'encoder-epoch-75-avg-11-chunk-16-left-128.int8.onnx',
      ),
      AiSubModelFile(
        name: 'decoder-epoch-75-avg-11-chunk-16-left-128.onnx',
      ),
      AiSubModelFile(
        name: 'joiner-epoch-75-avg-11-chunk-16-left-128.int8.onnx',
      ),
      AiSubModelFile(name: 'tokens.txt'),
      AiSubModelFile(name: 'bpe.model'),
    ],
  ),
];

/// 按 code 取目录条目（找不到返回 null）。
AiSubModelEntry? aiSubModelByCode(String code) {
  for (final e in aiSubModelCatalog) {
    if (e.code == code) return e;
  }
  return null;
}
