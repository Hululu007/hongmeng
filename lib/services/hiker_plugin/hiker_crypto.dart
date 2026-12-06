// 海阔垫片·加解密与编码层（L3 垫片材料，hiker_runtime 组装进驱动
// 脚本；纯 JS、无宿主依赖，可独立在 Node 台验证）。
//
// 内容三段：
// 1. 字节/base64/hex + MD5/SHA1/SHA256/HMAC + AES 核心——与 idj 垫片
//    同源实现（idj_prelude 已在 Node 台与真插件验过），仅前缀改 __hk；
// 2. RSA（BigInt 模幂 + DER 解析 SPKI/PKCS#8/PKCS#1，PKCS#1 v1.5
//    填充，含长数据分段）与海阔内置全局 aesEncode/aesDecode/
//    rsaEncrypt/rsaDecrypt/md5/base64Encode/base64Decode/rc4；
// 3. Rhino Java 桥窄垫片：java.lang.reflect.Array、java.lang.Byte、
//    java.security.KeyFactory + spec、javax.crypto.Cipher +
//    SecretKeySpec/IvParameterSpec——QuickJS 没有 Rhino 的 java 全局，
//    直用 javax 写加解密的海阔引擎（如瓜子影视 gz）靠本段跑通。
const String hikerCryptoJs = r'''
var __hkB64Chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';

var __hkSha256K = [1116352408, 1899447441, 3049323471, 3921009573, 961987163, 1508970993, 2453635748, 2870763221, 3624381080, 310598401, 607225278, 1426881987, 1925078388, 2162078206, 2614888103, 3248222580, 3835390401, 4022224774, 264347078, 604807628, 770255983, 1249150122, 1555081692, 1996064986, 2554220882, 2821834349, 2952996808, 3210313671, 3336571891, 3584528711, 113926993, 338241895, 666307205, 773529912, 1294757372, 1396182291, 1695183700, 1986661051, 2177026350, 2456956037, 2730485921, 2820302411, 3259730800, 3345764771, 3516065817, 3600352804, 4094571909, 275423344, 430227734, 506948616, 659060556, 883997877, 958139571, 1322822218, 1537002063, 1747873779, 1955562222, 2024104815, 2227730452, 2361852424, 2428436474, 2756734187, 3204031479, 3329325298];

var __hkAesCache = null;

function __hkStrToBytes(str) {
  var out = [];
  var s = String(str);
  for (var i = 0; i < s.length; i++) {
    var c = s.charCodeAt(i);
    if (c < 0x80) { out.push(c); }
    else if (c < 0x800) {
      out.push(0xc0 | (c >> 6), 0x80 | (c & 0x3f));
    } else if (c >= 0xd800 && c <= 0xdbff && i + 1 < s.length) {
      var c2 = s.charCodeAt(++i);
      var cp = 0x10000 + ((c - 0xd800) << 10) + (c2 - 0xdc00);
      out.push(0xf0 | (cp >> 18), 0x80 | ((cp >> 12) & 0x3f),
        0x80 | ((cp >> 6) & 0x3f), 0x80 | (cp & 0x3f));
    } else {
      out.push(0xe0 | (c >> 12), 0x80 | ((c >> 6) & 0x3f), 0x80 | (c & 0x3f));
    }
  }
  return out;
}

function __hkBytesToStr(bytes) {
  var out = '';
  var i = 0;
  while (i < bytes.length) {
    var b = bytes[i];
    if (b < 0x80) { out += String.fromCharCode(b); i += 1; }
    else if (b >= 0xc0 && b < 0xe0 && i + 1 < bytes.length) {
      out += String.fromCharCode(((b & 0x1f) << 6) | (bytes[i + 1] & 0x3f));
      i += 2;
    } else if (b >= 0xe0 && b < 0xf0 && i + 2 < bytes.length) {
      out += String.fromCharCode(((b & 0x0f) << 12) |
        ((bytes[i + 1] & 0x3f) << 6) | (bytes[i + 2] & 0x3f));
      i += 3;
    } else if (b >= 0xf0 && i + 3 < bytes.length) {
      var cp = ((b & 0x07) << 18) | ((bytes[i + 1] & 0x3f) << 12) |
        ((bytes[i + 2] & 0x3f) << 6) | (bytes[i + 3] & 0x3f);
      cp -= 0x10000;
      out += String.fromCharCode(0xd800 + (cp >> 10), 0xdc00 + (cp & 0x3ff));
      i += 4;
    } else { out += '�'; i += 1; }
  }
  return out;
}

function __hkBytesToB64(bytes) {
  var out = '';
  for (var i = 0; i < bytes.length; i += 3) {
    var a = bytes[i], b = i + 1 < bytes.length ? bytes[i + 1] : 0,
      c = i + 2 < bytes.length ? bytes[i + 2] : 0;
    out += __hkB64Chars[a >> 2];
    out += __hkB64Chars[((a & 3) << 4) | (b >> 4)];
    out += i + 1 < bytes.length ? __hkB64Chars[((b & 15) << 2) | (c >> 6)] : '=';
    out += i + 2 < bytes.length ? __hkB64Chars[c & 63] : '=';
  }
  return out;
}

function __hkB64ToBytes(text) {
  var clean = String(text).replace(/[^A-Za-z0-9+/=]/g, '');
  var out = [];
  for (var i = 0; i < clean.length; i += 4) {
    var a = __hkB64Chars.indexOf(clean[i]);
    var b = __hkB64Chars.indexOf(clean[i + 1]);
    var c = clean[i + 2] === '=' ? -1 : __hkB64Chars.indexOf(clean[i + 2]);
    var d = clean[i + 3] === '=' ? -1 : __hkB64Chars.indexOf(clean[i + 3]);
    if (a < 0 || b < 0) break;
    out.push(((a << 2) | (b >> 4)) & 0xff);
    if (c >= 0) out.push((((b & 15) << 4) | (c >> 2)) & 0xff);
    if (d >= 0 && c >= 0) out.push((((c & 3) << 6) | d) & 0xff);
  }
  return out;
}

function __hkBytesToHex(bytes) {
  var out = '';
  for (var i = 0; i < bytes.length; i++) {
    out += ('0' + bytes[i].toString(16)).slice(-2);
  }
  return out;
}

function __hkHexToBytes(text) {
  var clean = String(text).replace(/[^0-9a-fA-F]/g, '');
  var out = [];
  for (var i = 0; i + 1 < clean.length; i += 2) {
    out.push(parseInt(clean.substr(i, 2), 16));
  }
  return out;
}

function __hkDecodeInput(value, encoding) {
  var enc = String(encoding || 'utf8').toLowerCase();
  if (enc === 'base64') return __hkB64ToBytes(value);
  if (enc === 'hex') return __hkHexToBytes(value);
  return __hkStrToBytes(value);
}

function __hkEncodeOutput(bytes, encoding) {
  var enc = String(encoding || 'hex').toLowerCase();
  if (enc === 'base64') return __hkBytesToB64(bytes);
  if (enc === 'utf8') return __hkBytesToStr(bytes);
  return __hkBytesToHex(bytes);
}

function __hkRotl32(v, c) { return ((v << c) | (v >>> (32 - c))) | 0; }

function __hkRotr32(v, c) { return ((v >>> c) | (v << (32 - c))) | 0; }

function __hkMd5Bytes(input) {
  var S = [
    7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22,
    5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20,
    4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
    6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21,
  ];
  var K = [];
  for (var ki = 0; ki < 64; ki++) {
    K.push(Math.floor(Math.abs(Math.sin(ki + 1)) * 4294967296) | 0);
  }
  var msg = input.slice();
  var bitLen = msg.length * 8;
  msg.push(0x80);
  while (msg.length % 64 !== 56) msg.push(0);
  for (var li = 0; li < 4; li++) msg.push((bitLen >>> (li * 8)) & 0xff);
  for (var hi = 0; hi < 4; hi++) msg.push(0);
  var a0 = 0x67452301 | 0, b0 = 0xefcdab89 | 0, c0 = 0x98badcfe | 0,
    d0 = 0x10325476 | 0;
  for (var off = 0; off < msg.length; off += 64) {
    var M = [];
    for (var wi = 0; wi < 16; wi++) {
      M.push(msg[off + wi * 4] | (msg[off + wi * 4 + 1] << 8) |
        (msg[off + wi * 4 + 2] << 16) | (msg[off + wi * 4 + 3] << 24));
    }
    var A = a0, B = b0, C = c0, D = d0;
    for (var i = 0; i < 64; i++) {
      var F, g;
      if (i < 16) { F = (B & C) | (~B & D); g = i; }
      else if (i < 32) { F = (D & B) | (~D & C); g = (5 * i + 1) % 16; }
      else if (i < 48) { F = B ^ C ^ D; g = (3 * i + 5) % 16; }
      else { F = C ^ (B | ~D); g = (7 * i) % 16; }
      var tmp = D;
      D = C;
      C = B;
      B = (B + __hkRotl32((A + F + K[i] + M[g]) | 0, S[i])) | 0;
      A = tmp;
    }
    a0 = (a0 + A) | 0; b0 = (b0 + B) | 0; c0 = (c0 + C) | 0; d0 = (d0 + D) | 0;
  }
  var out = [];
  [a0, b0, c0, d0].forEach(function (w) {
    out.push(w & 0xff, (w >>> 8) & 0xff, (w >>> 16) & 0xff, (w >>> 24) & 0xff);
  });
  return out;
}

function __hkSha1Bytes(input) {
  var msg = input.slice();
  var bitLen = msg.length * 8;
  msg.push(0x80);
  while (msg.length % 64 !== 56) msg.push(0);
  for (var li = 0; li < 4; li++) msg.push(0);
  for (var bi = 3; bi >= 0; bi--) msg.push((bitLen >>> (bi * 8)) & 0xff);
  var h = [0x67452301 | 0, 0xefcdab89 | 0, 0x98badcfe | 0, 0x10325476 | 0,
    0xc3d2e1f0 | 0];
  for (var off = 0; off < msg.length; off += 64) {
    var w = [];
    for (var wi = 0; wi < 16; wi++) {
      w.push(msg[off + wi * 4] << 24 | msg[off + wi * 4 + 1] << 16 |
        msg[off + wi * 4 + 2] << 8 | msg[off + wi * 4 + 3]);
    }
    for (var t = 16; t < 80; t++) {
      w.push(__hkRotl32(w[t - 3] ^ w[t - 8] ^ w[t - 14] ^ w[t - 16], 1));
    }
    var a = h[0], b = h[1], c = h[2], d = h[3], e = h[4];
    for (var i = 0; i < 80; i++) {
      var f, k;
      if (i < 20) { f = (b & c) | (~b & d); k = 0x5a827999 | 0; }
      else if (i < 40) { f = b ^ c ^ d; k = 0x6ed9eba1 | 0; }
      else if (i < 60) { f = (b & c) | (b & d) | (c & d); k = 0x8f1bbcdc | 0; }
      else { f = b ^ c ^ d; k = 0xca62c1d6 | 0; }
      var tmp = (__hkRotl32(a, 5) + f + e + k + w[i]) | 0;
      e = d; d = c; c = __hkRotl32(b, 30); b = a; a = tmp;
    }
    h[0] = (h[0] + a) | 0; h[1] = (h[1] + b) | 0; h[2] = (h[2] + c) | 0;
    h[3] = (h[3] + d) | 0; h[4] = (h[4] + e) | 0;
  }
  var out = [];
  h.forEach(function (w) {
    out.push((w >>> 24) & 0xff, (w >>> 16) & 0xff, (w >>> 8) & 0xff, w & 0xff);
  });
  return out;
}

function __hkSha256Bytes(input) {
  var H = [1779033703, 3144134277, 1013904242, 2773480762, 1359893119,
    2600822924, 528734635, 1541459225];
  var msg = input.slice();
  var bitLen = msg.length * 8;
  msg.push(0x80);
  while (msg.length % 64 !== 56) msg.push(0);
  for (var li = 0; li < 4; li++) msg.push(0);
  for (var bi = 3; bi >= 0; bi--) msg.push((bitLen >>> (bi * 8)) & 0xff);
  function S0(x) { return __hkRotr32(x, 7) ^ __hkRotr32(x, 18) ^ (x >>> 3); }
  function S1(x) { return __hkRotr32(x, 17) ^ __hkRotr32(x, 19) ^ (x >>> 10); }
  function s0(x) { return __hkRotr32(x, 2) ^ __hkRotr32(x, 13) ^ __hkRotr32(x, 22); }
  function s1(x) { return __hkRotr32(x, 6) ^ __hkRotr32(x, 11) ^ __hkRotr32(x, 25); }
  for (var off = 0; off < msg.length; off += 64) {
    var w = [];
    for (var wi = 0; wi < 16; wi++) {
      w.push((msg[off + wi * 4] << 24 | msg[off + wi * 4 + 1] << 16 |
        msg[off + wi * 4 + 2] << 8 | msg[off + wi * 4 + 3]) | 0);
    }
    for (var t = 16; t < 64; t++) {
      w.push((S1(w[t - 2]) + w[t - 7] + S0(w[t - 15]) + w[t - 16]) | 0);
    }
    var a = H[0] | 0, b = H[1] | 0, c = H[2] | 0, d = H[3] | 0,
      e = H[4] | 0, f = H[5] | 0, g = H[6] | 0, h = H[7] | 0;
    for (var i = 0; i < 64; i++) {
      var ch = (e & f) ^ (~e & g);
      var maj = (a & b) ^ (a & c) ^ (b & c);
      var t1 = (h + s1(e) + ch + (__hkSha256K[i] | 0) + w[i]) | 0;
      var t2 = (s0(a) + maj) | 0;
      h = g; g = f; f = e; e = (d + t1) | 0;
      d = c; c = b; b = a; a = (t1 + t2) | 0;
    }
    H[0] = (H[0] + a) | 0; H[1] = (H[1] + b) | 0; H[2] = (H[2] + c) | 0;
    H[3] = (H[3] + d) | 0; H[4] = (H[4] + e) | 0; H[5] = (H[5] + f) | 0;
    H[6] = (H[6] + g) | 0; H[7] = (H[7] + h) | 0;
  }
  var out = [];
  H.forEach(function (w) {
    out.push((w >>> 24) & 0xff, (w >>> 16) & 0xff, (w >>> 8) & 0xff, w & 0xff);
  });
  return out;
}

function __hkHashBytes(algo, bytes) {
  if (algo === 'md5') return __hkMd5Bytes(bytes);
  if (algo === 'sha1') return __hkSha1Bytes(bytes);
  if (algo === 'sha256') return __hkSha256Bytes(bytes);
  var e = new Error('不支持的哈希算法：' + algo);
  e.code = 'E_UNSUPPORTED';
  throw e;
}

function __hkHmacBytes(algo, keyBytes, msgBytes) {
  var blockSize = 64;
  var key = keyBytes.slice();
  if (key.length > blockSize) key = __hkHashBytes(algo, key);
  while (key.length < blockSize) key.push(0);
  var inner = key.map(function (b) { return b ^ 0x36; }).concat(msgBytes);
  var outer = key.map(function (b) { return b ^ 0x5c; })
    .concat(__hkHashBytes(algo, inner));
  return __hkHashBytes(algo, outer);
}

// OpenSSL EVP_BytesToKey（MD5 链，CryptoJS EvpKDF 的底层口径，
// SOURCE-COMPAT #41）：D_i = MD5(D_{i-1} + 口令 + 盐)，iterations>1
// 时每块再迭代 MD5；拼接到目标长度截断。口令式 AES（Salted__
// 容器）的 key/IV 就从这条链派生（key 32 + IV 16 = 48 字节）。
function __hkEvpKdfBytes(passBytes, saltBytes, totalLen, iterations) {
  var out = [];
  var block = [];
  var count = iterations || 1;
  var salt = saltBytes || [];
  while (out.length < totalLen) {
    block = __hkMd5Bytes(block.concat(passBytes).concat(salt));
    for (var i = 1; i < count; i++) block = __hkMd5Bytes(block);
    out = out.concat(block);
  }
  return out.slice(0, totalLen);
}

// PBKDF2（RFC 2898，HMAC-<algo> 作 PRF，SOURCE-COMPAT #41）。
function __hkPbkdf2Bytes(algo, passBytes, saltBytes, iterations, totalLen) {
  var out = [];
  var blockIdx = 1;
  var count = iterations || 1;
  var salt = saltBytes || [];
  while (out.length < totalLen) {
    var msg = salt.concat([
      (blockIdx >>> 24) & 0xff, (blockIdx >>> 16) & 0xff,
      (blockIdx >>> 8) & 0xff, blockIdx & 0xff]);
    var u = __hkHmacBytes(algo, passBytes, msg);
    var t = u.slice();
    for (var i = 1; i < count; i++) {
      u = __hkHmacBytes(algo, passBytes, u);
      for (var j = 0; j < t.length; j++) t[j] ^= u[j];
    }
    out = out.concat(t);
    blockIdx++;
  }
  return out.slice(0, totalLen);
}

function __hkAesTables() {
  if (__hkAesCache) return __hkAesCache;
  function mul(a, b) {
    var p = 0;
    for (var i = 0; i < 8; i++) {
      if (b & 1) p ^= a;
      var hi = a & 0x80;
      a = (a << 1) & 0xff;
      if (hi) a ^= 0x1b;
      b >>= 1;
    }
    return p;
  }
  var sbox = [], invSbox = [];
  for (var x = 0; x < 256; x++) {
    var inv = 0;
    if (x !== 0) {
      for (var y = 1; y < 256; y++) {
        if (mul(x, y) === 1) { inv = y; break; }
      }
    }
    var s = inv;
    function rot(v, c) { return ((v << c) | (v >> (8 - c))) & 0xff; }
    s = (inv ^ rot(inv, 1) ^ rot(inv, 2) ^ rot(inv, 3) ^ rot(inv, 4) ^ 0x63) & 0xff;
    sbox[x] = s;
    invSbox[s] = x;
  }
  __hkAesCache = { sbox: sbox, invSbox: invSbox, mul: mul };
  return __hkAesCache;
}

function __hkAesExpandKey(keyBytes) {
  var tables = __hkAesTables();
  var Nk = keyBytes.length / 4;
  var Nr = Nk + 6;
  var w = [];
  for (var i = 0; i < keyBytes.length; i++) w.push(keyBytes[i]);
  var rcon = 1;
  for (var i = Nk; i < 4 * (Nr + 1); i++) {
    var temp = [w[(i - 1) * 4], w[(i - 1) * 4 + 1], w[(i - 1) * 4 + 2],
      w[(i - 1) * 4 + 3]];
    if (i % Nk === 0) {
      temp = [tables.sbox[temp[1]] ^ rcon, tables.sbox[temp[2]],
        tables.sbox[temp[3]], tables.sbox[temp[0]]];
      rcon = tables.mul(rcon, 2);
    } else if (Nk > 6 && i % Nk === 4) {
      temp = [tables.sbox[temp[0]], tables.sbox[temp[1]],
        tables.sbox[temp[2]], tables.sbox[temp[3]]];
    }
    for (var j = 0; j < 4; j++) {
      w.push(w[(i - Nk) * 4 + j] ^ temp[j]);
    }
  }
  return { roundKeys: w, rounds: Nr };
}

function __hkAesCryptBlock(input, expanded, encrypt) {
  var tables = __hkAesTables();
  var sbox = encrypt ? tables.sbox : tables.invSbox;
  var rk = expanded.roundKeys;
  var state = input.slice();
  function addRoundKey(round) {
    for (var i = 0; i < 16; i++) state[i] ^= rk[round * 16 + i];
  }
  function subBytes() {
    for (var i = 0; i < 16; i++) state[i] = sbox[state[i]];
  }
  function shiftRows() {
    var t = state.slice();
    // state 以列主序存放：state[col*4+row]
    if (encrypt) {
      for (var r = 0; r < 4; r++) {
        for (var c = 0; c < 4; c++) {
          state[c * 4 + r] = t[((c + r) % 4) * 4 + r];
        }
      }
    } else {
      for (var r2 = 0; r2 < 4; r2++) {
        for (var c2 = 0; c2 < 4; c2++) {
          state[c2 * 4 + r2] = t[((c2 - r2 + 4) % 4) * 4 + r2];
        }
      }
    }
  }
  function mixColumns() {
    for (var c = 0; c < 4; c++) {
      var a0 = state[c * 4], a1 = state[c * 4 + 1], a2 = state[c * 4 + 2],
        a3 = state[c * 4 + 3];
      if (encrypt) {
        state[c * 4] = tables.mul(a0, 2) ^ tables.mul(a1, 3) ^ a2 ^ a3;
        state[c * 4 + 1] = a0 ^ tables.mul(a1, 2) ^ tables.mul(a2, 3) ^ a3;
        state[c * 4 + 2] = a0 ^ a1 ^ tables.mul(a2, 2) ^ tables.mul(a3, 3);
        state[c * 4 + 3] = tables.mul(a0, 3) ^ a1 ^ a2 ^ tables.mul(a3, 2);
      } else {
        state[c * 4] = tables.mul(a0, 14) ^ tables.mul(a1, 11) ^
          tables.mul(a2, 13) ^ tables.mul(a3, 9);
        state[c * 4 + 1] = tables.mul(a0, 9) ^ tables.mul(a1, 14) ^
          tables.mul(a2, 11) ^ tables.mul(a3, 13);
        state[c * 4 + 2] = tables.mul(a0, 13) ^ tables.mul(a1, 9) ^
          tables.mul(a2, 14) ^ tables.mul(a3, 11);
        state[c * 4 + 3] = tables.mul(a0, 11) ^ tables.mul(a1, 13) ^
          tables.mul(a2, 9) ^ tables.mul(a3, 14);
      }
    }
  }
  var rounds = expanded.rounds;
  if (encrypt) {
    addRoundKey(0);
    for (var round = 1; round < rounds; round++) {
      subBytes(); shiftRows(); mixColumns(); addRoundKey(round);
    }
    subBytes(); shiftRows(); addRoundKey(rounds);
  } else {
    addRoundKey(rounds);
    for (var round2 = rounds - 1; round2 >= 1; round2--) {
      subBytes(); shiftRows(); addRoundKey(round2); mixColumns();
    }
    subBytes(); shiftRows(); addRoundKey(0);
  }
  return state;
}

// ---- 字节级 AES 入口（供内置 aes 函数与 Java 桥共用） ----
function __hkAesRunBytes(input, keyBytes, ivBytes, mode, encrypt) {
  if ([16, 24, 32].indexOf(keyBytes.length) < 0) {
    throw new Error('AES 密钥长度必须是 16/24/32 字节');
  }
  var expanded = __hkAesExpandKey(keyBytes);
  var data = input.slice();
  var out = [];
  var off, block, enc, dec, cipherBlock;
  if (mode === 'ecb') {
    if (encrypt) {
      var padLen = 16 - (data.length % 16);
      for (var pi = 0; pi < padLen; pi++) data.push(padLen);
      for (off = 0; off < data.length; off += 16) {
        out = out.concat(__hkAesCryptBlock(data.slice(off, off + 16), expanded, true));
      }
    } else {
      for (off = 0; off < data.length; off += 16) {
        out = out.concat(__hkAesCryptBlock(data.slice(off, off + 16), expanded, false));
      }
      var pad = out.length ? out[out.length - 1] : 0;
      if (pad > 0 && pad <= 16) out = out.slice(0, out.length - pad);
    }
    return out;
  }
  if (!ivBytes || ivBytes.length !== 16) throw new Error('AES-CBC 需要 16 字节 IV');
  var prev = ivBytes.slice();
  if (encrypt) {
    var padLen2 = 16 - (data.length % 16);
    for (var pj = 0; pj < padLen2; pj++) data.push(padLen2);
    for (off = 0; off < data.length; off += 16) {
      block = data.slice(off, off + 16).map(function (b, idx) { return b ^ prev[idx]; });
      enc = __hkAesCryptBlock(block, expanded, true);
      out = out.concat(enc);
      prev = enc;
    }
  } else {
    for (off = 0; off < data.length; off += 16) {
      cipherBlock = data.slice(off, off + 16);
      dec = __hkAesCryptBlock(cipherBlock, expanded, false)
        .map(function (b, idx) { return b ^ prev[idx]; });
      out = out.concat(dec);
      prev = cipherBlock;
    }
    var pad2 = out.length ? out[out.length - 1] : 0;
    if (pad2 > 0 && pad2 <= 16) out = out.slice(0, out.length - pad2);
  }
  return out;
}

function __hkAesRunText(text, opts, encrypt) {
  opts = opts || {};
  var key = __hkDecodeInput(opts.key || '', opts.keyEncoding || 'utf8');
  var input = __hkDecodeInput(text, opts.inputEncoding || (encrypt ? 'utf8' : 'base64'));
  var mode = String(opts.mode || 'cbc').toLowerCase();
  var iv = (mode === 'ecb') ? null
    : __hkDecodeInput(opts.iv || '', opts.ivEncoding || 'utf8');
  var out = __hkAesRunBytes(input, key, iv, mode, encrypt);
  return __hkEncodeOutput(out, opts.outputEncoding || (encrypt ? 'base64' : 'utf8'));
}

// ---- RSA（BigInt + DER 解析，PKCS#1 v1.5 填充） ----
function __hkDerTlv(bytes, off) {
  var lenByte = bytes[off + 1];
  var len, hdr;
  if (lenByte < 0x80) { len = lenByte; hdr = 2; }
  else {
    var n = lenByte & 0x7f;
    len = 0; hdr = 2 + n;
    for (var i = 0; i < n; i++) len = len * 256 + bytes[off + 2 + i];
  }
  return { tag: bytes[off], len: len, contentOff: off + hdr, end: off + hdr + len };
}
function __hkDerChildren(bytes, off, len) {
  var out = [];
  var end = off + len;
  var p = off;
  while (p < end) {
    var t = __hkDerTlv(bytes, p);
    out.push({ tag: t.tag, content: bytes.slice(t.contentOff, t.end) });
    p = t.end;
  }
  return out;
}
function __hkBytesToBig(bytes) {
  if (!bytes.length) return 0n;
  var clean = bytes.slice();
  while (clean.length > 1 && clean[0] === 0) clean.shift();
  return BigInt('0x' + clean.map(function (b) {
    return ('0' + b.toString(16)).slice(-2);
  }).join(''));
}
function __hkBigToBytes(n, k) {
  var hex = n.toString(16);
  if (hex.length % 2) hex = '0' + hex;
  var out = [];
  for (var i = 0; i < hex.length; i += 2) out.push(parseInt(hex.substr(i, 2), 16));
  while (out.length < k) out.unshift(0);
  return out.slice(out.length - k);
}
function __hkModPow(base, exp, mod) {
  var result = 1n;
  base = base % mod;
  while (exp > 0n) {
    if (exp & 1n) result = (result * base) % mod;
    exp >>= 1n;
    base = (base * base) % mod;
  }
  return result;
}
function __hkRsaParsePublic(der) {
  var top = __hkDerTlv(der, 0);
  var kids = __hkDerChildren(der, top.contentOff, top.len);
  if (kids.length >= 2 && kids[1].tag === 0x03) {
    var keyBytes = kids[1].content.slice(1); // BIT STRING 未用位数
    var t2 = __hkDerTlv(keyBytes, 0);
    kids = __hkDerChildren(keyBytes, t2.contentOff, t2.len);
  }
  return { n: __hkBytesToBig(kids[0].content), e: __hkBytesToBig(kids[1].content) };
}
function __hkRsaParsePrivate(der) {
  var top = __hkDerTlv(der, 0);
  var kids = __hkDerChildren(der, top.contentOff, top.len);
  for (var i = 0; i < kids.length; i++) {
    if (kids[i].tag === 0x04) { // PKCS#8：OCTET STRING 内嵌 PKCS#1
      var t2 = __hkDerTlv(kids[i].content, 0);
      kids = __hkDerChildren(kids[i].content, t2.contentOff, t2.len);
      break;
    }
  }
  return {
    n: __hkBytesToBig(kids[1].content),
    e: __hkBytesToBig(kids[2].content),
    d: __hkBytesToBig(kids[3].content),
  };
}
function __hkRsaBlockLen(n) { return Math.ceil(n.toString(16).length / 2); }
function __hkRsaEncryptBlock(block, pub) {
  var k = __hkRsaBlockLen(pub.n);
  var psLen = k - block.length - 3;
  if (psLen < 8) throw new Error('RSA 数据过长');
  var em = [0, 2];
  while (em.length < 2 + psLen) em.push(Math.floor(Math.random() * 255) + 1);
  em.push(0);
  em = em.concat(block);
  return __hkBigToBytes(__hkModPow(__hkBytesToBig(em), pub.e, pub.n), k);
}
function __hkRsaDecryptBlock(block, priv) {
  var k = __hkRsaBlockLen(priv.n);
  var em = __hkBigToBytes(__hkModPow(__hkBytesToBig(block), priv.d, priv.n), k);
  if (em[0] !== 0 || (em[1] !== 1 && em[1] !== 2)) {
    throw new Error('RSA 解密填充无效');
  }
  var i = 2;
  while (i < em.length && em[i] !== 0) i++;
  return em.slice(i + 1);
}
function __hkRsaEncryptBytes(dataBytes, pub) {
  var k = __hkRsaBlockLen(pub.n);
  var chunk = k - 11;
  if (!dataBytes.length) return __hkRsaEncryptBlock([], pub);
  var out = [];
  for (var off = 0; off < dataBytes.length; off += chunk) {
    out = out.concat(__hkRsaEncryptBlock(dataBytes.slice(off, off + chunk), pub));
  }
  return out;
}
function __hkRsaDecryptBytes(dataBytes, priv) {
  var k = __hkRsaBlockLen(priv.n);
  var out = [];
  for (var off = 0; off + k <= dataBytes.length; off += k) {
    out = out.concat(__hkRsaDecryptBlock(dataBytes.slice(off, off + k), priv));
  }
  return out;
}

// ---- 海阔内置加解密/编码全局（指南内置函数子集） ----
function __hkPadKeyBytes(keyBytes) {
  var b = keyBytes.slice();
  if (b.length <= 16) { while (b.length < 16) b.push(0); }
  else if (b.length <= 24) { while (b.length < 24) b.push(0); }
  else { while (b.length < 32) b.push(0); b = b.slice(0, 32); }
  return b;
}
function __hkAesViaConfig(text, key, iv, cfg, encrypt) {
  cfg = cfg || {};
  var transformation = String(cfg.mode || cfg.transformation || 'AES/CBC/PKCS5Padding');
  var useIv = transformation.indexOf('/ECB/') < 0;
  var keyBytes = __hkPadKeyBytes(__hkDecodeInput(String(key || ''),
    cfg.keyEncoding || 'utf8'));
  var ivBytes = useIv ? __hkDecodeInput(String(iv || ''), cfg.ivEncoding || 'utf8') : null;
  var input = __hkDecodeInput(String(text),
    cfg.inputEncoding || (encrypt ? 'utf8' : 'base64'));
  var out = __hkAesRunBytes(input, keyBytes, ivBytes, useIv ? 'cbc' : 'ecb', encrypt);
  return __hkEncodeOutput(out, cfg.outputEncoding || (encrypt ? 'base64' : 'utf8'));
}
function aesEncode(text, key, iv, cfg) { return __hkAesViaConfig(text, key, iv, cfg, true); }
function aesDecode(text, key, iv, cfg) { return __hkAesViaConfig(text, key, iv, cfg, false); }
function rsaEncrypt(data, key, options) {
  var pub = __hkRsaParsePublic(__hkB64ToBytes(String(key).replace(/\s+/g, '')));
  return __hkBytesToB64(__hkRsaEncryptBytes(__hkStrToBytes(String(data)), pub));
}
function rsaDecrypt(data, key, options) {
  var priv = __hkRsaParsePrivate(__hkB64ToBytes(String(key).replace(/\s+/g, '')));
  return __hkBytesToStr(__hkRsaDecryptBytes(
    __hkB64ToBytes(String(data).replace(/\s+/g, '')), priv));
}
function md5(text) { return __hkBytesToHex(__hkMd5Bytes(__hkStrToBytes(String(text)))); }
function base64Encode(text) { return __hkBytesToB64(__hkStrToBytes(String(text))); }
function base64Decode(text) { return __hkBytesToStr(__hkB64ToBytes(String(text))); }
function decodeStr(str, charset) { return String(str); } // 非 UTF-8 字符集未支持：直通
function encodeStr(str, charset) { return String(str); }
function __hkRc4Bytes(data, keyBytes) {
  var S = [];
  for (var i = 0; i < 256; i++) S[i] = i;
  var j = 0, t;
  for (var i2 = 0; i2 < 256; i2++) {
    j = (j + S[i2] + keyBytes[i2 % keyBytes.length]) % 256;
    t = S[i2]; S[i2] = S[j]; S[j] = t;
  }
  var out = [], a = 0, b = 0;
  for (var n = 0; n < data.length; n++) {
    a = (a + 1) % 256;
    b = (b + S[a]) % 256;
    t = S[a]; S[a] = S[b]; S[b] = t;
    out.push(data[n] ^ S[(S[a] + S[b]) % 256]);
  }
  return out;
}
var rc4 = {
  encode: function (data, key, charset) {
    return __hkBytesToB64(__hkRc4Bytes(__hkStrToBytes(String(data)),
      __hkStrToBytes(String(key))));
  },
  decode: function (data, key, charset) {
    return __hkBytesToStr(__hkRc4Bytes(__hkB64ToBytes(String(data)),
      __hkStrToBytes(String(key))));
  },
};

// ---- Rhino Java 桥窄垫片（QuickJS 无 java 全局；部分海阔规则的
// 引擎直用 javax.crypto/java.security 写加解密，如瓜子影视 gz） ----
function __hkJavaUnsigned(arr) {
  var out = [];
  if (!arr) return out;
  for (var i = 0; i < arr.length; i++) out.push(arr[i] & 0xff);
  return out;
}
function __hkJavaSigned(bytes) {
  return bytes.map(function (b) { return b >= 128 ? b - 256 : b; });
}
function __hkJavaCipher(transformation) {
  var parts = String(transformation).split('/');
  var alg = (parts[0] || '').toUpperCase();
  var mode = (parts[1] || 'ECB').toLowerCase();
  var state = { op: 0, key: null, iv: null };
  return {
    init: function (opmode, key, params) {
      state.op = opmode;
      state.key = key;
      if (params && params.__bytes) state.iv = __hkJavaUnsigned(params.__bytes);
    },
    doFinal: function (input) {
      var bytes = __hkJavaUnsigned(input || []);
      var encrypt = state.op === 1;
      var out;
      if (alg === 'AES') {
        var keyBytes = state.key && state.key.__bytes
          ? __hkJavaUnsigned(state.key.__bytes) : [];
        out = __hkAesRunBytes(bytes, keyBytes, state.iv,
          mode === 'cbc' ? 'cbc' : 'ecb', encrypt);
      } else if (alg === 'RSA') {
        if (encrypt) {
          if (!state.key || !state.key.__hkRsaPub) throw new Error('RSA 加密需要公钥');
          out = __hkRsaEncryptBytes(bytes, state.key.__hkRsaPub);
        } else {
          if (!state.key || !state.key.__hkRsaPriv) throw new Error('RSA 解密需要私钥');
          out = __hkRsaDecryptBytes(bytes, state.key.__hkRsaPriv);
        }
      } else {
        throw new Error('不支持的 Cipher：' + transformation);
      }
      return __hkJavaSigned(out);
    },
  };
}
var java = {
  lang: {
    reflect: {
      Array: {
        newInstance: function (type, len) {
          var a = [];
          for (var i = 0; i < len; i++) a.push(0);
          return a;
        },
      },
    },
    Byte: { TYPE: 'byte' },
  },
  security: {
    KeyFactory: {
      getInstance: function (alg) {
        return {
          generatePublic: function (spec) {
            return { __hkRsaPub: __hkRsaParsePublic(spec.__bytes) };
          },
          generatePrivate: function (spec) {
            return { __hkRsaPriv: __hkRsaParsePrivate(spec.__bytes) };
          },
        };
      },
    },
    spec: {
      X509EncodedKeySpec: function (bytes) { this.__bytes = __hkJavaUnsigned(bytes); },
      PKCS8EncodedKeySpec: function (bytes) { this.__bytes = __hkJavaUnsigned(bytes); },
    },
  },
};
var javax = {
  crypto: {
    Cipher: {
      ENCRYPT_MODE: 1,
      DECRYPT_MODE: 2,
      getInstance: function (transformation) { return __hkJavaCipher(transformation); },
    },
    spec: {
      SecretKeySpec: function (bytes, alg) {
        this.__bytes = __hkJavaUnsigned(bytes);
        this.__alg = alg;
      },
      IvParameterSpec: function (bytes) { this.__bytes = __hkJavaUnsigned(bytes); },
    },
  },
};

''';
