// DsPlayer 编程调试 · Node.js 运行时示例
// 完整 Node 24：require / fetch / fs / process 全可用（无 drpy 注入）。
console.log("Hello from Node", process.version);
console.log("fetch 可用:", typeof fetch === "function");
_result = 6 * 7;   // Node 档不经 evalScript，_result 约定仅 py 生效；此处演示注释
