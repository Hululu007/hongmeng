/// 115 账号密码登录的密码学纯函数（独立文件，不进 `cloud_providers.dart`
/// 的 part 体系，供单测与 sim 直接 import；协议出处见
/// `Pan115Provider` 内注释）。
///
/// 115 官网登录页 login-api.js（cdnassets.115.com，2026-12-10 实取）：
/// - `passwordTransform` = 官网 JS 的 e(t)：48 位 hex 口令按 g=[0,2,4,16]
///   做换位变换，否则取 sha1；
/// - `passwordLevel` = 官网 JS 的 n(t)：口令强度档；
/// - `ssoPassword` = 官网 JS 的 sha1_pwd；
/// - `rsaEncryptPassword` = JSEncrypt 同款 RSAES-PKCS1-v1_5 加密后 base64，
///   公钥是 getKey 回包的 base64 后 PEM 文本（也接受原始 PEM）。
///   RSA 用纯 Dart BigInt 实现，不引入 pointycastle（DS 仓内无此依赖，
///   发版外不动 pubspec）；DER 解析手写步进，不依赖 ASN.1 库。
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;

/// sha1 的 hex 小写串。
String pan115Sha1Hex(String text) =>
    crypto.sha1.convert(utf8.encode(text)).toString();

/// 官网 login-api.js 的 e(t)：48 位 hex 口令按 g=[0,2,4,16] 做换位
/// 变换，否则取 sha1。逐句对照原 JS：先按全部 48 位 hex 之和的奇偶
/// 改首位（减 (sum%2)*2，负了加 16），再从 g 尾到头循环——每次先整
/// 体反转，取 g[o] 位置的字符当步长 splice 出一位，与队尾 pop 出的
/// 一位比对，相等才继续（不等即停；splice 越界时取出的 undefined 也
/// 判不等停）。每轮净减 2 位，全过剩 40 位。只影响 ssopw 的计算
/// （passwd 字段固定用 sha1(密码)）。
String pan115PasswordTransform(String password) {
  if (password.length == 48 &&
      RegExp(r'^[0-9a-fA-F]{48}$').hasMatch(password)) {
    final chars = password.toLowerCase().split('');
    var sum = 0;
    for (final c in chars) {
      sum += int.parse(c, radix: 16);
    }
    var first = int.parse(chars[0], radix: 16) - (sum % 2) * 2;
    if (first < 0) first += 16;
    chars[0] = first.toRadixString(16);
    const g = [0, 2, 4, 16];
    for (var o = g.length - 1; o >= 0; o--) {
      for (var i = 0, j = chars.length - 1; i < j; i++, j--) {
        final tmp = chars[i];
        chars[i] = chars[j];
        chars[j] = tmp;
      }
      final a = g[o];
      final digit = int.parse(chars[a], radix: 16);
      final at = a + digit;
      final removed = at >= 0 && at < chars.length ? chars.removeAt(at) : null;
      final popped = chars.removeLast();
      if (removed != popped) break;
    }
    return chars.join();
  }
  return pan115Sha1Hex(password);
}

/// 官网 login-api.js 的 n(t)：口令强度档（字符种类数 + 长度>8 加 1，
/// 长度<=5 为 0）。
int pan115PasswordLevel(String password) {
  if (password.length <= 5) return 0;
  var bits = 0;
  for (var i = 0; i < password.length; i++) {
    final c = password.codeUnitAt(i);
    if (c >= 48 && c <= 57) {
      bits |= 1;
    } else if (c >= 65 && c <= 90) {
      bits |= 2;
    } else if (c >= 97 && c <= 122) {
      bits |= 4;
    } else {
      bits |= 8;
    }
  }
  var count = 0;
  var rest = bits;
  for (var k = 0; k < 4; k++) {
    if ((rest & 1) == 1) count++;
    rest >>= 1;
  }
  return count + (password.length > 8 ? 1 : 0);
}

/// 官网 login-api.js 的 sha1_pwd：sha1( sha1( transform(密码) +
/// sha1(账号) ) + ssoext大写 )。
String pan115SsoPassword(String password, String account, String ssoext) {
  final inner = pan115Sha1Hex(
    '${pan115PasswordTransform(password)}${pan115Sha1Hex(account)}',
  );
  return pan115Sha1Hex('$inner${ssoext.toUpperCase()}');
}

/// sha256 摘要字节（PKCE code_challenge 用）。
List<int> pan115Sha256Bytes(List<int> bytes) =>
    crypto.sha256.convert(bytes).bytes;

/// 16 字节随机 hex（ssoext：每次登录现取，不复用）。
String pan115NewSsoExt() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

/// JSEncrypt 同款：RSAES-PKCS1-v1_5 加密后 base64。公钥是 getKey
/// 回包的 base64 后 PEM 文本（也接受原始 PEM）。
String pan115RsaEncryptPassword(String base64Key, String plain) {
  final key = pan115ParseRsaPublicKey(base64Key);
  final plainBytes = utf8.encode(plain);
  final k = (key.modulus.bitLength + 7) ~/ 8;
  if (plainBytes.length > k - 11) {
    throw const FormatException('RSA 明文超出公钥长度');
  }
  // PKCS#1 v1.5 加密块：00 02 PS 00 M，PS 为非零随机字节。
  final random = Random.secure();
  final padded = Uint8List(k);
  padded[1] = 0x02;
  for (var i = 2; i < k - plainBytes.length - 1; i++) {
    var b = 0;
    while (b == 0) {
      b = random.nextInt(256);
    }
    padded[i] = b;
  }
  padded.setRange(k - plainBytes.length, k, plainBytes);
  final m = _pan115BigIntFromBytes(padded);
  final c = m.modPow(key.exponent, key.modulus);
  return base64Encode(_pan115BytesFromBigInt(c, k));
}

/// 解析 PEM 格式 RSA 公钥（SubjectPublicKeyInfo DER，手写步进，
/// 不依赖 ASN.1 解析器的具体 API 形态）。
({BigInt modulus, BigInt exponent}) pan115ParseRsaPublicKey(String keyText) {
  var text = keyText.trim();
  if (!text.contains('-----BEGIN')) {
    text = utf8.decode(base64Decode(text));
  }
  final derB64 = text
      .split('\n')
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty && !l.startsWith('-----'))
      .join();
  final der = base64Decode(derB64);
  final top = _pan115ReadDerTlv(der, 0);
  if (top.tag != 0x30) {
    throw const FormatException('RSA 公钥格式不对');
  }
  final alg = _pan115ReadDerTlv(top.value, 0);
  final bitString = _pan115ReadDerTlv(top.value, alg.next);
  if (bitString.tag != 0x03 || bitString.value.isEmpty) {
    throw const FormatException('RSA 公钥格式不对');
  }
  // BIT STRING 首字节是未用比特数（0），其余是内层 SEQ 的 DER。
  final innerDer = bitString.value.sublist(1);
  final innerTop = _pan115ReadDerTlv(innerDer, 0);
  final modulusTlv = _pan115ReadDerTlv(innerTop.value, 0);
  final exponentTlv = _pan115ReadDerTlv(innerTop.value, modulusTlv.next);
  return (
    modulus: _pan115DerInt(modulusTlv.value),
    exponent: _pan115DerInt(exponentTlv.value),
  );
}

({int tag, Uint8List value, int next}) _pan115ReadDerTlv(
  Uint8List bytes,
  int start,
) {
  var offset = start;
  final tag = bytes[offset++];
  var length = bytes[offset++];
  if (length & 0x80 != 0) {
    final count = length & 0x7f;
    length = 0;
    for (var i = 0; i < count; i++) {
      length = (length << 8) | bytes[offset++];
    }
  }
  final value = Uint8List.fromList(bytes.sublist(offset, offset + length));
  return (tag: tag, value: value, next: offset + length);
}

BigInt _pan115DerInt(Uint8List bytes) {
  final hex = StringBuffer();
  for (final b in bytes) {
    hex.write(b.toRadixString(16).padLeft(2, '0'));
  }
  return BigInt.parse(hex.toString(), radix: 16);
}

BigInt _pan115BigIntFromBytes(Uint8List bytes) {
  var value = BigInt.zero;
  for (final b in bytes) {
    value = (value << 8) | BigInt.from(b);
  }
  return value;
}

Uint8List _pan115BytesFromBigInt(BigInt value, int length) {
  final out = Uint8List(length);
  var v = value;
  for (var i = length - 1; i >= 0; i--) {
    out[i] = (v & BigInt.from(0xff)).toInt();
    v >>= 8;
  }
  return out;
}
