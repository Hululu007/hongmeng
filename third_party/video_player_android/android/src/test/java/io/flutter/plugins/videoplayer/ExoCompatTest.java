// Copyright 2013 The Flutter Authors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

package io.flutter.plugins.videoplayer;

import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

import org.junit.Test;
import org.junit.runner.RunWith;
import org.junit.runners.JUnit4;

/** D4 门控真值表单测（docs/player/HARMONY-EXO-COMPAT-DESIGN.md §3.3，本 fork 新增）。 */
@RunWith(JUnit4.class)
public class ExoCompatTest {
  private static final boolean RELEASE = false;
  private static final boolean DEBUG = true;

  @Test
  public void debugBuild_alwaysEnablesFallback_evenOnNonHuaweiDevices() {
    assertTrue(VideoPlayerPlugin.shouldEnableDecoderFallback(DEBUG, "Xiaomi", "MIUI 14"));
    assertTrue(VideoPlayerPlugin.shouldEnableDecoderFallback(DEBUG, null, null));
  }

  @Test
  public void huaweiFamily_enablesFallback_onReleaseBuilds() {
    assertTrue(VideoPlayerPlugin.shouldEnableDecoderFallback(RELEASE, "HUAWEI", "EMUI 12"));
    assertTrue(VideoPlayerPlugin.shouldEnableDecoderFallback(RELEASE, "huawei", "HarmonyOS 4.2"));
    assertTrue(VideoPlayerPlugin.shouldEnableDecoderFallback(RELEASE, "HONOR", "MagicOS 7.1"));
    assertTrue(VideoPlayerPlugin.shouldEnableDecoderFallback(RELEASE, "honor", "magic-prefix"));
  }

  @Test
  public void harmonyOrMagicDisplay_enablesFallback_evenWithOtherManufacturer() {
    assertTrue(
        VideoPlayerPlugin.shouldEnableDecoderFallback(RELEASE, "Xiaomi", "harmonyos-build"));
    assertTrue(VideoPlayerPlugin.shouldEnableDecoderFallback(RELEASE, "samsung", "MagicOS-x"));
  }

  @Test
  public void otherVendors_stayDisabled_onReleaseBuilds() {
    assertFalse(VideoPlayerPlugin.shouldEnableDecoderFallback(RELEASE, "Xiaomi", "MIUI 14"));
    assertFalse(VideoPlayerPlugin.shouldEnableDecoderFallback(RELEASE, "samsung", "One UI 6"));
    assertFalse(VideoPlayerPlugin.shouldEnableDecoderFallback(RELEASE, "OnePlus", "OxygenOS"));
    assertFalse(VideoPlayerPlugin.shouldEnableDecoderFallback(RELEASE, null, null));
    // 子串语义边界（§3.3 决策表）：maker 侧只查 huawei/honor——"magicmouse" 不触发；
    // display 侧只查 harmonyos/magic——"honour" 不触发
    assertFalse(VideoPlayerPlugin.shouldEnableDecoderFallback(RELEASE, "magicmouse", "stock"));
    assertFalse(VideoPlayerPlugin.shouldEnableDecoderFallback(RELEASE, "honour", "stock"));
  }
}
