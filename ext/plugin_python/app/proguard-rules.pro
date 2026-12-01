# Chaquopy 运行时自带 consumer proguard 规则（反射入口已自保）；
# 这里补插件自身的入口保持（AIDL Stub 经显式引用 R8 可达，双保险）
-keep class com.dsplayer.plugin.python.** { *; }
-keep class com.chaquo.python.** { *; }
