# Flutter APK 集成极简自主 Coding Agent 实施文档

> 状态：背景资料 ｜ 最后更新：2026-09-15

本项目基于 **Flutter (Dart) + NextChat (移动端 H5 离线包)** 架构，实现了一个具备**前台流式思考展现**、**后台离线多语言脚本测试 (JS/Py/Shell)** 以及 **用户随时打断纠偏** 闭环能力的轻量级智能体（Agent）。

---

## 📂 1. 项目目录与静态资源准备

### 1.1 前端 UI (NextChat) 导出
你无需修改 NextChat 的源码，只需将其打包为纯静态的 Web 产物：
1. 克隆官方仓库：`git clone https://github.com/ChatGPTNextWeb/ChatGPT-Next-Web.git`
2. 在项目根目录下执行编译命令（导出为静态文件模式）：
   ```bash
   npm install
   npm run build
   # 部分 Next.js 版本使用 export 导出静态目录
   npx next build && npx next export
   ```
3. 编译完成后，会生成一个 `out` 或 `dist` 文件夹（包含 `index.html`, `_next` 文件夹等）。

### 1.2 Flutter 目录结构规划
将上述 NextChat 的编译产物完整拷贝到 Flutter 工程的 `assets` 目录下：

```text
my_flutter_app/
├── assets/
│   └── nextchat/
│       ├── index.html        <-- NextChat 核心入口
│       ├── favicon.ico
│       └── _next/            <-- 静态 JS/CSS 资源目录
├── lib/
│   ├── main.dart
│   └── agent_page.dart       <-- Agent 核心看板与双向拦截逻辑
└── pubspec.yaml
```

### 1.3 `pubspec.yaml` 依赖配置
在 Flutter 配置文件中引入必要的 WebView 拦截库和 http 网络库：

```yaml
dependencies:
  flutter:
    sdk: flutter
  # 强大的本地 WebView 插件，提供 Fetch/XHR 拦截能力
  flutter_inappwebview: ^6.0.0 
  # 用于大模型 SSE 流式通信
  http: ^1.2.0

flutter:
  assets:
    - assets/nextchat/
    - assets/nextchat/_next/static/chunks/
    - assets/nextchat/_next/static/css/
    # 确保 NextChat 的所有子目录和静态文件都被包含进打包资产中
```

---

## 🛠️ 2. Flutter 核心实现代码 (`agent_page.dart`)

请将以下 Dart 代码完整复制到你的 Flutter 项目中。该文件完整实现了：
* **WebView 加载与 Fetch 网络请求拦截**。
* **大模型 SSE（Server-Sent Events）流式思考转发**。
* **后台离线 MCP 工具调用（支持多语言脚本及合格率校验）**。
* **前台用户随时点击物理打断并封存残缺上下文机制**。

```dart
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:http/http.dart' as http;

class McpAgentPage extends StatefulWidget {
  const McpAgentPage({super.key});

  @override
  State<McpAgentPage> createState() => _McpAgentPageState();
}

class _McpAgentPageState extends State<McpAgentPage> {
  InAppWebViewController? _webViewController;
  http.Client? _activeHttpClient;
  bool _isInterrupted = false;

  // 大模型 API 配置（替换为你自己的端点与密钥）
  final String _openAiBaseUrl = "https://api.deepseek.com/v1/chat/completions";
  final String _apiKey = "sk-xxxxxxxxxxxxxxxxxxxxxxxx";
  final String _modelName = "deepseek-chat"; 

  /// 📥 核心方法：打断当前模型的思考并切断网络流
  void _interruptAgent() {
    if (_activeHttpClient != null) {
      setState(() {
        _isInterrupted = true;
      });
      _activeHttpClient!.close(); // 强行切断底层网络 socket 连接
      _activeHttpClient = null;
      debugPrint("⛔ [Agent System] 用户手动中断了思考流。");
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("智能脚本助手"),
        actions: [
          if (_activeHttpClient != null)
            IconButton(
              icon: const Icon(Icons.stop_circle, color: Colors.red, size: 28),
              onPressed: _interruptAgent, // 悬浮或顶部随时打断按钮
            )
        ],
      ),
      body: SafeArea(
        child: InAppWebView(
          initialUrlRequest: URLRequest(url: WebUri("asset:///assets/nextchat/index.html")),
          initialSettings: InAppWebViewSettings(
            javaScriptEnabled: true,
            domStorageEnabled: true, // 必须开启，供 NextChat 存储手机本地历史记录
            allowFileAccessFromFileURLs: true,
          ),
          onWebViewCreated: (controller) => _webViewController = controller,
          
          // 拦截 NextChat 以为发往云端的大模型请求
          shouldInterceptFetchRequest: (controller, fetchRequest) async {
            if (fetchRequest.url.toString().contains("/v1/chat/completions")) {
              var bodyText = utf8.decode(fetchRequest.body!);
              var nextChatMessages = jsonDecode(bodyText)["messages"];

              final streamController = StreamController<List<int>>();
              _isInterrupted = false; // 重置打断状态

              // 开启异步 Agent 闭环状态机
              _runAgentStreamLoop(nextChatMessages, streamController);

              // 完美伪装成标准的流式服务器，骗过 NextChat 前端
              return FetchRequestResponse(
                body: streamController.stream,
                statusCode: 200,
                headers: {
                  "Content-Type": "text/event-stream",
                  "Cache-Control": "no-cache",
                  "Connection": "keep-alive"
                },
              );
            }
            return fetchRequest;
          },
        ),
      ),
    );
  }

  /// Agent 核心 ReAct 状态机循环（流式转发 + 离线 Debug + 打断封存）
  Future<void> _runAgentStreamLoop(List<dynamic> nextChatMessages, StreamController<List<int>> sc) async {
    // 构建全局上下文长链，注入系统设定的规矩
    List<Map<String, dynamic>> messages = [
      {
        "role": "system",
        "content": "你是一个手机自动化脚本专家。支持 js, py, shell 语言。\n"
                   "【关键规矩】：\n"
                   "1. 编写脚本时，必须调用 'run_script' 工具测试。收到不合格反馈后必须自动修改代码直至合格。\n"
                   "2. 请将你的思考过程包裹在 <think> 标签内吐出，NextChat 会将其渲染为漂亮的折叠框。\n"
                   "3. 如果用户中途打断并纠正你，说明你之前的方向错了，请根据最新指示重新调整。"
      },
      ...nextChatMessages.cast<Map<String, dynamic>>()
    ];

    try {
      // 外部大循环：控制 Agent 最多自主 Debug 修改 3 次
      for (int loop = 0; loop < 3; loop++) {
        if (_isInterrupted) break;

        // 初始化独立的网络请求客户端，用于支持随时 close 取消
        _activeHttpClient = http.Client();
        
        var request = http.Request('POST', Uri.parse(_openAiBaseUrl))
          ..headers.addAll({"Content-Type": "application/json", "Authorization": "Bearer $_apiKey"})
          ..body = jsonEncode({
            "model": _modelName,
            "messages": messages,
            "stream": true, // 开启流式通道
            "tools": _getMcpTools()
          });

        setState(() {}); // 触发 UI 更新，显示打断按钮
        var response = await _activeHttpClient!.send(request);
        
        String currentTurnReply = "";
        Map<String, dynamic>? pendingToolCall;

        try {
          // 逐行解析大模型下发的流式数据
          await for (var line in response.stream.transform(utf8.decoder).transform(const LineSplitter())) {
            if (_isInterrupted) break; // 捕获到打断标志，立即停止解析当前流

            if (line.isEmpty || !line.startsWith("data: ")) continue;
            String dataStr = line.substring(6).trim();
            if (dataStr == "[DONE]") break;

            var chunk = jsonDecode(dataStr);
            var delta = chunk["choices"]["delta"];

            // A. 流式转发：将正常的正文或思考链数据同步写入 WebView
            if (delta["content"] != null || delta["reasoning_content"] != null) {
              String content = delta["content"] ?? delta["reasoning_content"];
              currentTurnReply += content;
              sc.add(utf8.encode("$line\n\n")); // 逐字在手机端 NextChat 上渲染
            }

            // B. 拼装大模型传过来的流式工具参数片段
            if (delta["tool_calls"] != null) {
              var tc = delta["tool_calls"];
              pendingToolCall ??= {"id": tc["id"], "name": tc["function"]["name"], "arguments": ""};
              if (tc["function"]["arguments"] != null) {
                pendingToolCall["arguments"] += tc["function"]["arguments"];
              }
            }
          }
        } catch (streamException) {
          debugPrint("流式连接被安全关闭");
        }

        // 🚨【纠偏基石】：不论是正常结束还是被打断，都必须将大模型现有的残缺输出封存进上下文
        if (currentTurnReply.isNotEmpty) {
          messages.add({"role": "assistant", "content": currentTurnReply});
        }

        // 如果被打断，不再向下调用 MCP 工具，直接通知前端流结束并跳出
        if (_isInterrupted) {
          sc.add(utf8.encode("data: [DONE]\n\n"));
          break;
        }

        // C. 离线工具测试与合格判定
        if (pendingToolCall != null) {
          String toolName = pendingToolCall["name"];
          var toolArgs = jsonDecode(pendingToolCall["arguments"]);

          // 向前端发送伪数据，提示用户 Agent 正在本地跑脚本测试
          sc.add(utf8.encode("data: {\"choices\":[{\"delta\":{\"content\":\"\\n\\n⚙️ *[MCP Action] 正在本地运行多语言脚本并验证 JSON 合格率...*\\n\"}}]}\n\n"));

          // 🎯 触发核心 MCP 执行器（拿到脚本输出数据并判定是否合格）
          String mcpExecutionResult = await _executeLocalMcpTool(toolName, toolArgs);

          // 将测试结果（不合格原因/报错日志）作为 tool 角色喂回上下文
          messages.add({
            "role": "tool",
            "tool_call_id": pendingToolCall["id"],
            "name": toolName,
            "content": mcpExecutionResult
          });

          pendingToolCall = null; // 清空暂存，进入下一轮 for 循环让模型自我 Debug
        } else {
          // 模型输出了最终合格答案，没有提出工具请求，退出闭环状态机
          break;
        }
      }
    } catch (globalEx) {
      sc.add(utf8.encode("data: {\"choices\":[{\"delta\":{\"content\":\"系统运行异常: ${globalEx.toString()}\"}}]}

"));
    } finally {
      if (!sc.isClosed) {
        sc.add(utf8.encode("data: [DONE]\n\n"));
        await sc.close();
      }
      setState(() {
        _activeHttpClient = null;
      });
    }
  }

  /// 🎯 3. 本地多语言 MCP 工具核心执行器与合格率拦截判定
  Future<String> _executeLocalMcpTool(String name, Map<String, dynamic> args) async {
    if (name != "run_script") return jsonEncode({"is_success": false, "error_msg": "未知工具"});
    
    String lang = args["language"] ?? "js";
    String code = args["code"] ?? "";
    String rawScriptOutput = "";

    try {
      // Step A: 根据语言路由到不同的 APK 本地执行引擎
      if (lang == "shell") {
        // 执行底层 Android Shell 脚本命令
        var processResult = await Process.run('sh', ['-c', code]);
        rawScriptOutput = processResult.stdout.toString() + processResult.stderr.toString();
      } else if (lang == "js") {
        // TODO: 可集成 flutter_js 插件包：rawScriptOutput = await _jsRuntime.evaluate(code);
        rawScriptOutput = '{"status": "processing", "score": 75, "msg": "未达到合格标准"}'; // 模拟不合格输出
      } else if (lang == "py") {
        // TODO: 可集成 chaquopy 插件包：rawScriptOutput = await Chaquopy.execute(code);
        rawScriptOutput = "Python 运行时异常：No module named pandas"; // 模拟脚本崩溃
      }

      // Step B: 尝试校验脚本吐出的数据是否为标准 JSON
      Map<String, dynamic> outputJson;
      try {
        outputJson = jsonDecode(rawScriptOutput.trim());
      } catch (jsonErr) {
        // 如果连 JSON 都没吐出来，直接打回让模型重写
        return jsonEncode({
          "is_success": false,
          "error_msg": "不合格！脚本未纯净地输出 JSON。原始输出为: $rawScriptOutput。请重新检查代码，确保最后只输出标准的 JSON 字符串。"
        });
      }

      // Step C: 核心判定指标：拦截并审查 JSON 内容是否合格
      bool isQualified = false;
      String mcpFeedbackText = "";

      // 🏆 你的业务合格逻辑（示例：分值必须 >= 90 且 status 必须为成功）
      if (outputJson.containsKey("score") && outputJson["score"] >= 90) {
        isQualified = true;
      } else {
        isQualified = false;
        mcpFeedbackText = "不合格！当前脚本输出 JSON 为: $rawScriptOutput。未达到 score >= 90 的业务合格要求，请继续调整脚本内的算法重新测试。";
      }

      // Step D: 将结果打包打包回大模型
      if (isQualified) {
        return jsonEncode({
          "is_success": true,
          "message": "验证合格！可以结束任务并向用户汇报。",
          "verified_data": outputJson
        });
      } else {
        return jsonEncode({"is_success": false, "error_msg": mcpFeedbackText});
      }

    } catch (crashEx) {
      // 脚本崩溃（如语法错等），直接返给大模型，让大模型自己看异常堆栈去修复
      return jsonEncode({
        "is_success": false,
        "error_msg": "脚本运行期崩溃，异常堆栈: ${crashEx.toString()}。请立刻修复此 Bug 重新测试。"
      });
    }
  }

  /// ⚙️ 4. 向大模型注册的自定义 MCP 协议规范定义
  List<Map<String, dynamic>> _getMcpTools() {
    return [{
      "type": "function",
      "function": {
        "name": "run_script",
        "description": "执行大模型编写的测试脚本。支持多语言，环境会自动解析脚本最后输出的 JSON 并审查其是否合格。如果不合格，系统会告知原因，你必须根据反馈继续修复并重新调用测试，直至完全通过。",
        "parameters": {
          "type": "object",
          "properties": {
            "language": {
              "type": "string",
              "enum": ["js", "py", "shell"],
              "description": "指定要在 APK 内部运行的语言系统"
            },
            "code": {
              "type": "string",
              "description": "脚本代码体。确保你的脚本最后能且仅能通过标准打印（console.log或print）输出单行的标准 JSON 供系统断言。"
            }
          },
          "required": ["language", "code"]
        }
      }
    }];
  }
}
```

---

## 📈 3. 生产部署环境上线检查单（Checklist）

在正式运行和编译发布 APK 前，请确保以下配置已无误：

1. **跨域与安全协议 (Cleartext Permit)**
   如果你的大模型 API 不是 HTTPS 的，或者本地测试需要加载本地 Http 资源，请务必在 Android 的 `AndroidManifest.xml` 的 `<application>` 标签中加入：
   `android:usesCleartextTraffic="true"`
2. **大模型选型要求**
   强烈建议在多语言 Agent 中优先选择支持 **原生思考流（Reasoning Content）** 并且 **Function Calling 能力极强** 的模型。
3. **前端 H5 防揉碎配置**
   有些 React/Next.js 框架在导出 H5 离线包时，文件引用使用了绝对路径（如 `/_next/static`）。请确保检查 NextChat 打包出的 `index.html` 中的引用路径。在本地 WebView 中加载时，若发现白屏，需将绝对路径批量替换为相对路径（如 `./_next/static`）。
4. **打断机制体验调优**
   在 `_runAgentStreamLoop` 中，我们在每次大循环开头都利用 `if (_isInterrupted)` 拦截。这不仅可以打断当前大模型说话的这一轮，还能保证大模型由于发现代码不合格**正准备发起第 2 次/第 3 次自动 Debug 重试调用工具的间隙**，也能一并被用户精准扼杀。
