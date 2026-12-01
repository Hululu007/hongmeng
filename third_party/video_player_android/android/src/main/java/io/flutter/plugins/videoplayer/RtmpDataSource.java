// Copyright 2013 The Flutter Authors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

package io.flutter.plugins.videoplayer;

import android.net.Uri;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import androidx.media3.common.C;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.datasource.BaseDataSource;
import androidx.media3.datasource.DataSource;
import androidx.media3.datasource.DataSpec;
import androidx.media3.datasource.TransferListener;
import io.antmedia.rtmp_client.RtmpClient;
import io.antmedia.rtmp_client.RtmpClient.RtmpIOException;
import java.io.IOException;

/**
 * A Real-Time Messaging Protocol (RTMP) {@link DataSource}（media3 适配版，实现
 * 参考 Google ExoPlayer v2 官方 extensions/rtmp——io.antmedia:rtmp-client
 * 3.2.0 同源）。仅由 {@link RtmpVideoAsset} 对 rtmp/rtmps scheme 挂载，
 * http/https/HLS/DASH 路径零接触。
 */
@UnstableApi
final class RtmpDataSource extends BaseDataSource {

  /** {@link DataSource.Factory} for {@link RtmpDataSource} instances. */
  static final class Factory implements DataSource.Factory {

    @Nullable private TransferListener transferListener;

    Factory setTransferListener(@Nullable TransferListener transferListener) {
      this.transferListener = transferListener;
      return this;
    }

    @NonNull
    @Override
    public DataSource createDataSource() {
      RtmpDataSource dataSource = new RtmpDataSource();
      if (transferListener != null) {
        dataSource.addTransferListener(transferListener);
      }
      return dataSource;
    }
  }

  @Nullable private RtmpClient rtmpClient;
  @Nullable private Uri uri;

  RtmpDataSource() {
    super(/* isNetwork= */ true);
  }

  @Override
  public long open(@NonNull DataSpec dataSpec) throws RtmpIOException {
    transferInitializing(dataSpec);
    rtmpClient = new RtmpClient();
    rtmpClient.open(dataSpec.uri.toString(), false);
    this.uri = dataSpec.uri;
    transferStarted(dataSpec);
    // 直播流无长度边界
    return C.LENGTH_UNSET;
  }

  @Override
  public int read(@NonNull byte[] buffer, int offset, int length) throws IOException {
    int bytesRead = rtmpClient != null ? rtmpClient.read(buffer, offset, length) : -1;
    if (bytesRead == -1) {
      return C.RESULT_END_OF_INPUT;
    }
    bytesTransferred(bytesRead);
    return bytesRead;
  }

  @Override
  public void close() {
    if (uri != null) {
      uri = null;
      transferEnded();
    }
    if (rtmpClient != null) {
      rtmpClient.close();
      rtmpClient = null;
    }
  }

  @Override
  @Nullable
  public Uri getUri() {
    return uri;
  }
}
