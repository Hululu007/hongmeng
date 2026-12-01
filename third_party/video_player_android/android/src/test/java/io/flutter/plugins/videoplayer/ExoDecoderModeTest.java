// Copyright 2013 The Flutter Authors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

package io.flutter.plugins.videoplayer;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

import androidx.media3.exoplayer.mediacodec.MediaCodecInfo;
import java.util.Arrays;
import java.util.List;
import org.junit.After;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.junit.runners.JUnit4;

/** E1 解码方式切换单测（docs/player/EXO-DECODER-MODE-DESIGN.md §3，fork 新增）。 */
@RunWith(JUnit4.class)
public class ExoDecoderModeTest {

  @After
  public void resetPreference() {
    VideoPlayerPlugin.setDecoderOrderPreference("auto");
  }

  @Test
  public void preferenceNormalization_swFirst_only() {
    VideoPlayerPlugin.setDecoderOrderPreference("sw_first");
    assertTrue(VideoPlayerPlugin.isSoftwareFirst());
  }

  @Test
  public void preferenceNormalization_hw_and_auto_and_null_stayHardwareFirst() {
    // hw 与 auto 同行为（尽力并回退语义），Dart 侧不发包
    VideoPlayerPlugin.setDecoderOrderPreference("hw");
    assertFalse(VideoPlayerPlugin.isSoftwareFirst());
    VideoPlayerPlugin.setDecoderOrderPreference("auto");
    assertFalse(VideoPlayerPlugin.isSoftwareFirst());
    VideoPlayerPlugin.setDecoderOrderPreference(null);
    assertFalse(VideoPlayerPlugin.isSoftwareFirst());
  }

  private static MediaCodecInfo info(String name, boolean softwareOnly) {
    return MediaCodecInfo.newInstance(
        name, "video/avc", "video/avc", /* capabilities= */ null,
        /* hardwareAccelerated= */ !softwareOnly,
        /* softwareOnly= */ softwareOnly,
        /* vendor= */ !name.startsWith("c2.android"),
        /* forceDisableAdaptiveVideoWorkaround= */ false,
        /* detachedSurfaceSupported= */ false);
  }

  @Test
  public void sortSoftwareFirst_movesSoftwareEntriesToFront_stably() {
    List<MediaCodecInfo> input =
        Arrays.asList(
            info("OMX.hisi.video.decoder.avc", false),
            info("c2.android.avc.decoder", true),
            info("OMX.qcom.video.decoder.avc", false),
            info("c2.android.hevc.decoder", true));
    List<MediaCodecInfo> sorted = VideoPlayerPlugin.sortSoftwareFirst(input);
    assertEquals("c2.android.avc.decoder", sorted.get(0).name);
    assertEquals("c2.android.hevc.decoder", sorted.get(1).name);
    assertEquals("OMX.hisi.video.decoder.avc", sorted.get(2).name);
    assertEquals("OMX.qcom.video.decoder.avc", sorted.get(3).name);
  }

  @Test
  public void sortSoftwareFirst_keepsRelativeOrderWithinGroups() {
    List<MediaCodecInfo> input =
        Arrays.asList(
            info("OMX.b.video.decoder", false),
            info("c2.android.a.decoder", true),
            info("OMX.a.video.decoder", false),
            info("c2.android.b.decoder", true));
    List<MediaCodecInfo> sorted = VideoPlayerPlugin.sortSoftwareFirst(input);
    assertEquals("c2.android.a.decoder", sorted.get(0).name);
    assertEquals("c2.android.b.decoder", sorted.get(1).name);
    assertEquals("OMX.b.video.decoder", sorted.get(2).name);
    assertEquals("OMX.a.video.decoder", sorted.get(3).name);
  }
}
