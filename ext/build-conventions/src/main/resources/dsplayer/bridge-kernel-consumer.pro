# DsPlayer 插件 convention 自动注入（build-conventions，勿删）：
# 桥接式内核插件（docs/player/BRIDGE-KERNEL-DESIGN.md）的 R8 兜底——
# 本体经字符串反射加载桥类、经 IKernelBridge 接口转型调用：
# 1) 桥实现类按「implements IKernelBridge」匹配保留（无需知道具体类名，
#    第三方插件零配置——开不开 minify 都可用）；
# 2) 契约接口保留原名（本体 proguard-rules.pro 对契约包有同名 keep，
#    两侧成对：任一侧改名都会导致插件 dex 自载 stub → 两个 Class →
#    ClassCastException，荣耀 release 实锤）。
# 本规则对未开 minify 的插件空转（R8 不跑），对 python 等非桥接插件亦无副作用。
-keep class * implements com.dsplayer.ds_player.kernel_bridge.IKernelBridge { *; }
-keep class com.dsplayer.ds_player.kernel_bridge.IKernelBridge { *; }
-keep class com.dsplayer.ds_player.kernel_bridge.IKernelEventSink { *; }
