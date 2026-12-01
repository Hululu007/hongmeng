# Project-level configuration.
cmake_minimum_required(VERSION 3.14)
project(ds_player LANGUAGES CXX)

# 可执行文件名（open 版沿用 1.0 的 ds_player.exe 命名，与包名一致）。
set(BINARY_NAME "ds_player")

# 中文代码页(936)下 MSVC 会把插件 UTF-8 源码告警升级为错误(C4819/C2220)，强制 UTF-8
add_compile_options(/utf-8)

# Explicitly opt in to modern CMake behaviors to avoid warnings with recent
# versions of CMake.
cmake_policy(VERSION 3.14...3.25)

# Define build configuration option.
get_property(IS_MULTICONFIG GLOBAL PROPERTY GENERATOR_IS_MULTI_CONFIG)
if(IS_MULTICONFIG)
  set(CMAKE_CONFIGURATION_TYPES "Debug;Profile;Release"
    CACHE STRING "" FORCE)
else()
  if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
    set(CMAKE_BUILD_TYPE "Debug" CACHE
      STRING "Flutter build mode" FORCE)
    set_property(CACHE CMAKE_BUILD_TYPE PROPERTY STRINGS
      "Debug" "Profile" "Release")
  endif()
endif()
# Define settings for the Profile build mode.
set(CMAKE_EXE_LINKER_FLAGS_PROFILE "${CMAKE_EXE_LINKER_FLAGS_RELEASE}")
set(CMAKE_SHARED_LINKER_FLAGS_PROFILE "${CMAKE_SHARED_LINKER_FLAGS_RELEASE}")
set(CMAKE_C_FLAGS_PROFILE "${CMAKE_C_FLAGS_RELEASE}")
set(CMAKE_CXX_FLAGS_PROFILE "${CMAKE_CXX_FLAGS_RELEASE}")

# Use Unicode for all projects.
add_definitions(-DUNICODE -D_UNICODE)

# PC 拆包 P2（PC-NATIVE-PLUGIN-SPLIT-DESIGN §六）：libmpv-2.dll 改市场插件
# （mpv-win）分发后，media_kit_video_plugin / media_kit_native_event_loop 的
# 静态 libmpv 导入会让进程**启动期**即因缺 dll 拒载（Windows loader 静态
# 导入链）。/DELAYLOAD 把导入改首次调用时解析——宿主 ensureMpvLoaded 先以
# 绝对路径 DynamicLibrary.open 插件 dll，delay-load 解析器按模块名命中已
# 加载模块（Windows LoadLibrary 语义）。未装插件不触发 = 裸包正常起。
# 仅影响 Windows 构建（本文件不被 Android 消费），delayimp 为 MSVC 运行库。
add_link_options("/DELAYLOAD:libmpv-2.dll" "delayimp.lib")

# Compilation settings that should be applied to most targets.
#
# Be cautious about adding new options here, as plugins use this function by
# default. In most cases, you should add new options to specific targets instead
# of modifying this function.
function(APPLY_STANDARD_SETTINGS TARGET)
  target_compile_features(${TARGET} PUBLIC cxx_std_17)
  target_compile_options(${TARGET} PRIVATE /W4 /WX /wd"4100")
  target_compile_options(${TARGET} PRIVATE /EHsc)
  target_compile_definitions(${TARGET} PRIVATE "_HAS_EXCEPTIONS=0")
  target_compile_definitions(${TARGET} PRIVATE "$<$<CONFIG:Debug>:_DEBUG>")
endfunction()

# Flutter library and tool build rules.
set(FLUTTER_MANAGED_DIR "${CMAKE_CURRENT_SOURCE_DIR}/flutter")
add_subdirectory(${FLUTTER_MANAGED_DIR})

# Application build; see runner/CMakeLists.txt.
add_subdirectory("runner")


# Generated plugin build rules, which manage building the plugins and adding
# them to the application.
include(flutter/generated_plugins.cmake)


# === Installation ===
# Support files are copied into place next to the executable, so that it can
# run in place. This is done instead of making a separate bundle (as on Linux)
# so that building and running from within Visual Studio will work.
set(BUILD_BUNDLE_DIR "$<TARGET_FILE_DIR:${BINARY_NAME}>")
# Make the "install" step default, as it's required to run.
set(CMAKE_VS_INCLUDE_INSTALL_TO_DEFAULT_BUILD 1)
if(CMAKE_INSTALL_PREFIX_INITIALIZED_TO_DEFAULT)
  set(CMAKE_INSTALL_PREFIX "${BUILD_BUNDLE_DIR}" CACHE PATH "..." FORCE)
endif()

set(INSTALL_BUNDLE_DATA_DIR "${CMAKE_INSTALL_PREFIX}/data")
set(INSTALL_BUNDLE_LIB_DIR "${CMAKE_INSTALL_PREFIX}")

install(TARGETS ${BINARY_NAME} RUNTIME DESTINATION "${CMAKE_INSTALL_PREFIX}"
  COMPONENT Runtime)

install(FILES "${FLUTTER_ICU_DATA_FILE}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  COMPONENT Runtime)

install(FILES "${FLUTTER_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
  COMPONENT Runtime)

if(PLUGIN_BUNDLED_LIBRARIES)
  install(FILES "${PLUGIN_BUNDLED_LIBRARIES}"
    DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)
endif()

# QJS 爬虫引擎内置 dll（docs/plugin/PC-PLUGIN-DESIGN.md §4.1）：随安装包分发
# 到 exe 同目录，FFI 默认链 DynamicLibrary.open('quickjs_bridge.dll') 命中。
# 规范源 = packages/tvbox_native vendored 文件（qjs_ultra CI 发布时回拷对齐）
# ⚠️ PC 拆包（PC-NATIVE-PLUGIN-SPLIT-DESIGN §5.2）：**仅 Debug 配置安装**——
# debug 开发免装插件（FFI 默认链直接命中）；release 出包不含（正式分发
# 形态 = 市场插件 qjs-win，plugins/qjs-win/bin/ 加载优先级更高）
install(FILES "${CMAKE_SOURCE_DIR}/../packages/tvbox_native/native/windows/x64/quickjs_bridge.dll"
  DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
  CONFIGURATIONS Debug
  COMPONENT Runtime)

# T4-PHP 演示站种子（t4_demo_seed/，exe 旁整目录）：仅 PC 分发的种子兜底
# 源（services_tab._seedT4Demo 双源之兜底臂）——Android APK 严格控体积
# 不进 pubspec asset（Android php 包恒自带种子用不上兜底）
install(DIRECTORY "${CMAKE_SOURCE_DIR}/t4_demo_seed"
  DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
  COMPONENT Runtime)

# Copy the native assets provided by the build.dart from all packages.
set(NATIVE_ASSETS_DIR "${PROJECT_BUILD_DIR}native_assets/windows/")
install(DIRECTORY "${NATIVE_ASSETS_DIR}"
   DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
   COMPONENT Runtime)

# Fully re-copy the assets directory on each build to avoid having stale files
# from a previous install.
set(FLUTTER_ASSET_DIR_NAME "flutter_assets")
install(CODE "
  file(REMOVE_RECURSE \"${INSTALL_BUNDLE_DATA_DIR}/${FLUTTER_ASSET_DIR_NAME}\")
  " COMPONENT Runtime)
install(DIRECTORY "${PROJECT_BUILD_DIR}/${FLUTTER_ASSET_DIR_NAME}"
  DESTINATION "${INSTALL_BUNDLE_DATA_DIR}" COMPONENT Runtime)

# Install the AOT library on non-Debug builds only.
install(FILES "${AOT_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  CONFIGURATIONS Profile;Release
  COMPONENT Runtime)
