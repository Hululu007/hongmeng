plugins {
    id("com.android.application") version "9.1.0" apply false
    // Chaquopy 17.0.0：AGP 支持范围 7.3–9.2，Python 3.12 仅 64 位
    //（docs/plugin/PY-PLUGIN-DESIGN.md §三，前置调研 tmp/CHAQUOPY-RESEARCH.md）
    id("com.chaquo.python") version "17.0.0" apply false
}
