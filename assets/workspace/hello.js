// DsPlayer 编程调试 · JS 示例（QuickJS 运行时）
// console 输出到下方控制台；脚本内最后一个表达式的值会作为结果显示（⇒ 行）。
console.log("Hello from DsPlayer QuickJS!");

// so 内置 C 能力：cheerio(Lexbor) / URL / Buffer / crypto / fs / zlib
// 开箱即用（速查表见 docs/reference/quickjs-android-api-docs.html §23）。
const u = new URL("https://example.com/a?b=1");
console.log("query b =", u.searchParams.get("b"));
console.log("md5 =", crypto.createHash("md5").update("dsplayer").digest("hex"));

// 宿主注入：req / http / local（与 dr2 源同款；getProxy 在调试档降级）
// const r = req("https://httpbin.org/get");
// console.log(r.content);
