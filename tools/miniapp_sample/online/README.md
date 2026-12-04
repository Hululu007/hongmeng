# 在线站型样例（manifest-only）

这个目录只有一份 `manifest.json`，没有页面文件——这是在线站型
小程序的完整包形：清单经安装落账，页面在远端 `entry` 打开时直拉。

装法（任选其一）：

1. 把本文件放到任意 HTTP 服务上，在小程序列表页点「导入在线
   清单」，填它的网址；
2. 把本目录压成 zip（manifest.json 在包根）走 zip 导入——在线
   站型不查包内 entry 文件。

注意：样例 entry 指向 `https://example.com/`（仅占位，保证可
达）。真机验收生命周期/导航白名单时，把 entry 换成一个会调用
`window.ant` 的自备测试页地址再装。SDK 注入在在线站型走
AT_DOCUMENT_START＋onLoadStop 两层（无服务端注入），导航只放
行 entry 宿主与 `network.allowlist` 域，其余离站先确认。
