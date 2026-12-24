package com.yd.kesong.music;

import androidx.media3.common.Player;
import java.util.List;
import java.util.concurrent.CopyOnWriteArrayList;

/**
 * 支持运行时切换底层目标播放器的 Player 代理（供 LyricPlayer 继承）。
 * MediaSession 始终绑定同一个 LyricPlayer 实例，无缝换流时只切换 target，
 * 并把已注册的监听器迁移到新实例，从而保持媒体会话、通知栏与遥控器不中断。
 * 本文件所有 Player 接口方法均显式委托给当前 target。
 */
public class SwitchablePlayer extends androidx.media3.common.ForwardingPlayer {
    protected Player target;
    protected final List<Player.Listener> listeners = new CopyOnWriteArrayList<>();

    public SwitchablePlayer(Player initialTarget) {
        super(initialTarget);
        this.target = initialTarget;
    }

    public Player getTarget() {
        return target;
    }

    /**
     * 将监听器迁移到新底层播放器并更新 target。调用方负责在切换后做音量交接。
     */
    public synchronized void switchTarget(Player newTarget, boolean syncListeners) {
        if (newTarget == target) return;
        Player oldTarget = target;
        for (Player.Listener listener : listeners) {
            oldTarget.removeListener(listener);
        }
        target = newTarget;
        for (Player.Listener listener : listeners) {
            newTarget.addListener(listener);
        }
        if (syncListeners) {
            int state = newTarget.getPlaybackState();
            boolean playing = newTarget.isPlaying();
            for (Player.Listener listener : listeners) {
                listener.onPlaybackStateChanged(state);
                listener.onIsPlayingChanged(playing);
            }
        }
    }

    @Override
    public synchronized void addListener(Player.Listener listener) {
        if (!listeners.contains(listener)) {
            listeners.add(listener);
            target.addListener(listener);
        }
    }

    @Override
    public synchronized void removeListener(Player.Listener listener) {
        if (listeners.remove(listener)) {
            target.removeListener(listener);
        }
    }

    @Override
    public android.os.Looper getApplicationLooper() {
        return target.getApplicationLooper();
    }

    @Override
    public void setMediaItems(java.util.List<androidx.media3.common.MediaItem> p0) {
        target.setMediaItems(p0);
    }

    @Override
    public void setMediaItems(java.util.List<androidx.media3.common.MediaItem> p0, boolean p1) {
        target.setMediaItems(p0, p1);
    }

    @Override
    public void setMediaItems(java.util.List<androidx.media3.common.MediaItem> p0, int p1, long p2) {
        target.setMediaItems(p0, p1, p2);
    }

    @Override
    public void setMediaItem(androidx.media3.common.MediaItem p0) {
        target.setMediaItem(p0);
    }

    @Override
    public void setMediaItem(androidx.media3.common.MediaItem p0, long p1) {
        target.setMediaItem(p0, p1);
    }

    @Override
    public void setMediaItem(androidx.media3.common.MediaItem p0, boolean p1) {
        target.setMediaItem(p0, p1);
    }

    @Override
    public void addMediaItem(androidx.media3.common.MediaItem p0) {
        target.addMediaItem(p0);
    }

    @Override
    public void addMediaItem(int p0, androidx.media3.common.MediaItem p1) {
        target.addMediaItem(p0, p1);
    }

    @Override
    public void addMediaItems(java.util.List<androidx.media3.common.MediaItem> p0) {
        target.addMediaItems(p0);
    }

    @Override
    public void addMediaItems(int p0, java.util.List<androidx.media3.common.MediaItem> p1) {
        target.addMediaItems(p0, p1);
    }

    @Override
    public void moveMediaItem(int p0, int p1) {
        target.moveMediaItem(p0, p1);
    }

    @Override
    public void moveMediaItems(int p0, int p1, int p2) {
        target.moveMediaItems(p0, p1, p2);
    }

    @Override
    public void replaceMediaItem(int p0, androidx.media3.common.MediaItem p1) {
        target.replaceMediaItem(p0, p1);
    }

    @Override
    public void replaceMediaItems(int p0, int p1, java.util.List<androidx.media3.common.MediaItem> p2) {
        target.replaceMediaItems(p0, p1, p2);
    }

    @Override
    public void removeMediaItem(int p0) {
        target.removeMediaItem(p0);
    }

    @Override
    public void removeMediaItems(int p0, int p1) {
        target.removeMediaItems(p0, p1);
    }

    @Override
    public void clearMediaItems() {
        target.clearMediaItems();
    }

    @Override
    public boolean isCommandAvailable(int p0) {
        return target.isCommandAvailable(p0);
    }

    @Override
    public boolean canAdvertiseSession() {
        return target.canAdvertiseSession();
    }

    @Override
    public androidx.media3.common.Player.Commands getAvailableCommands() {
        return target.getAvailableCommands();
    }

    @Override
    public void prepare() {
        target.prepare();
    }

    @Override
    public int getPlaybackState() {
        return target.getPlaybackState();
    }

    @Override
    public int getPlaybackSuppressionReason() {
        return target.getPlaybackSuppressionReason();
    }

    @Override
    public boolean isPlaying() {
        return target.isPlaying();
    }

    @Override
    public androidx.media3.common.PlaybackException getPlayerError() {
        return target.getPlayerError();
    }

    @Override
    public void play() {
        target.play();
    }

    @Override
    public void pause() {
        target.pause();
    }

    @Override
    public void setPlayWhenReady(boolean p0) {
        target.setPlayWhenReady(p0);
    }

    @Override
    public boolean getPlayWhenReady() {
        return target.getPlayWhenReady();
    }

    @Override
    public void setRepeatMode(int p0) {
        target.setRepeatMode(p0);
    }

    @Override
    public int getRepeatMode() {
        return target.getRepeatMode();
    }

    @Override
    public void setShuffleModeEnabled(boolean p0) {
        target.setShuffleModeEnabled(p0);
    }

    @Override
    public boolean getShuffleModeEnabled() {
        return target.getShuffleModeEnabled();
    }

    @Override
    public boolean isLoading() {
        return target.isLoading();
    }

    @Override
    public void seekToDefaultPosition() {
        target.seekToDefaultPosition();
    }

    @Override
    public void seekToDefaultPosition(int p0) {
        target.seekToDefaultPosition(p0);
    }

    @Override
    public void seekTo(long p0) {
        target.seekTo(p0);
    }

    @Override
    public void seekTo(int p0, long p1) {
        target.seekTo(p0, p1);
    }

    @Override
    public long getSeekBackIncrement() {
        return target.getSeekBackIncrement();
    }

    @Override
    public void seekBack() {
        target.seekBack();
    }

    @Override
    public long getSeekForwardIncrement() {
        return target.getSeekForwardIncrement();
    }

    @Override
    public void seekForward() {
        target.seekForward();
    }

    @Override
    public boolean hasPreviousMediaItem() {
        return target.hasPreviousMediaItem();
    }

    @Override
    public void seekToPreviousMediaItem() {
        target.seekToPreviousMediaItem();
    }

    @Override
    public long getMaxSeekToPreviousPosition() {
        return target.getMaxSeekToPreviousPosition();
    }

    @Override
    public void seekToPrevious() {
        target.seekToPrevious();
    }

    @Override
    public boolean hasNextMediaItem() {
        return target.hasNextMediaItem();
    }

    @Override
    public void seekToNextMediaItem() {
        target.seekToNextMediaItem();
    }

    @Override
    public void seekToNext() {
        target.seekToNext();
    }

    @Override
    public void setPlaybackParameters(androidx.media3.common.PlaybackParameters p0) {
        target.setPlaybackParameters(p0);
    }

    @Override
    public void setPlaybackSpeed(float p0) {
        target.setPlaybackSpeed(p0);
    }

    @Override
    public androidx.media3.common.PlaybackParameters getPlaybackParameters() {
        return target.getPlaybackParameters();
    }

    @Override
    public void stop() {
        target.stop();
    }

    @Override
    public void release() {
        target.release();
    }

    @Override
    public androidx.media3.common.Tracks getCurrentTracks() {
        return target.getCurrentTracks();
    }

    @Override
    public androidx.media3.common.TrackSelectionParameters getTrackSelectionParameters() {
        return target.getTrackSelectionParameters();
    }

    @Override
    public void setTrackSelectionParameters(androidx.media3.common.TrackSelectionParameters p0) {
        target.setTrackSelectionParameters(p0);
    }

    @Override
    public androidx.media3.common.MediaMetadata getMediaMetadata() {
        return target.getMediaMetadata();
    }

    @Override
    public androidx.media3.common.MediaMetadata getPlaylistMetadata() {
        return target.getPlaylistMetadata();
    }

    @Override
    public void setPlaylistMetadata(androidx.media3.common.MediaMetadata p0) {
        target.setPlaylistMetadata(p0);
    }

    @Override
    public java.lang.Object getCurrentManifest() {
        return target.getCurrentManifest();
    }

    @Override
    public androidx.media3.common.Timeline getCurrentTimeline() {
        return target.getCurrentTimeline();
    }

    @Override
    public int getCurrentPeriodIndex() {
        return target.getCurrentPeriodIndex();
    }

    @Override
    public int getCurrentWindowIndex() {
        return target.getCurrentWindowIndex();
    }

    @Override
    public int getCurrentMediaItemIndex() {
        return target.getCurrentMediaItemIndex();
    }

    @Override
    public int getNextWindowIndex() {
        return target.getNextWindowIndex();
    }

    @Override
    public int getNextMediaItemIndex() {
        return target.getNextMediaItemIndex();
    }

    @Override
    public int getPreviousWindowIndex() {
        return target.getPreviousWindowIndex();
    }

    @Override
    public int getPreviousMediaItemIndex() {
        return target.getPreviousMediaItemIndex();
    }

    @Override
    public androidx.media3.common.MediaItem getCurrentMediaItem() {
        return target.getCurrentMediaItem();
    }

    @Override
    public int getMediaItemCount() {
        return target.getMediaItemCount();
    }

    @Override
    public androidx.media3.common.MediaItem getMediaItemAt(int p0) {
        return target.getMediaItemAt(p0);
    }

    @Override
    public long getDuration() {
        return target.getDuration();
    }

    @Override
    public long getCurrentPosition() {
        return target.getCurrentPosition();
    }

    @Override
    public long getBufferedPosition() {
        return target.getBufferedPosition();
    }

    @Override
    public int getBufferedPercentage() {
        return target.getBufferedPercentage();
    }

    @Override
    public long getTotalBufferedDuration() {
        return target.getTotalBufferedDuration();
    }

    @Override
    public boolean isCurrentWindowDynamic() {
        return target.isCurrentWindowDynamic();
    }

    @Override
    public boolean isCurrentMediaItemDynamic() {
        return target.isCurrentMediaItemDynamic();
    }

    @Override
    public boolean isCurrentWindowLive() {
        return target.isCurrentWindowLive();
    }

    @Override
    public boolean isCurrentMediaItemLive() {
        return target.isCurrentMediaItemLive();
    }

    @Override
    public long getCurrentLiveOffset() {
        return target.getCurrentLiveOffset();
    }

    @Override
    public boolean isCurrentWindowSeekable() {
        return target.isCurrentWindowSeekable();
    }

    @Override
    public boolean isCurrentMediaItemSeekable() {
        return target.isCurrentMediaItemSeekable();
    }

    @Override
    public boolean isPlayingAd() {
        return target.isPlayingAd();
    }

    @Override
    public int getCurrentAdGroupIndex() {
        return target.getCurrentAdGroupIndex();
    }

    @Override
    public int getCurrentAdIndexInAdGroup() {
        return target.getCurrentAdIndexInAdGroup();
    }

    @Override
    public long getContentDuration() {
        return target.getContentDuration();
    }

    @Override
    public long getContentPosition() {
        return target.getContentPosition();
    }

    @Override
    public long getContentBufferedPosition() {
        return target.getContentBufferedPosition();
    }

    @Override
    public androidx.media3.common.AudioAttributes getAudioAttributes() {
        return target.getAudioAttributes();
    }

    @Override
    public int getAudioSessionId() {
        return target.getAudioSessionId();
    }

    @Override
    public void setVolume(float p0) {
        target.setVolume(p0);
    }

    @Override
    public float getVolume() {
        return target.getVolume();
    }

    @Override
    public void mute() {
        target.mute();
    }

    @Override
    public void unmute() {
        target.unmute();
    }

    @Override
    public void clearVideoSurface() {
        target.clearVideoSurface();
    }

    @Override
    public void clearVideoSurface(android.view.Surface p0) {
        target.clearVideoSurface(p0);
    }

    @Override
    public void setVideoSurface(android.view.Surface p0) {
        target.setVideoSurface(p0);
    }

    @Override
    public void setVideoSurfaceHolder(android.view.SurfaceHolder p0) {
        target.setVideoSurfaceHolder(p0);
    }

    @Override
    public void clearVideoSurfaceHolder(android.view.SurfaceHolder p0) {
        target.clearVideoSurfaceHolder(p0);
    }

    @Override
    public void setVideoSurfaceView(android.view.SurfaceView p0) {
        target.setVideoSurfaceView(p0);
    }

    @Override
    public void clearVideoSurfaceView(android.view.SurfaceView p0) {
        target.clearVideoSurfaceView(p0);
    }

    @Override
    public void setVideoTextureView(android.view.TextureView p0) {
        target.setVideoTextureView(p0);
    }

    @Override
    public void clearVideoTextureView(android.view.TextureView p0) {
        target.clearVideoTextureView(p0);
    }

    @Override
    public androidx.media3.common.VideoSize getVideoSize() {
        return target.getVideoSize();
    }

    @Override
    public androidx.media3.common.util.Size getSurfaceSize() {
        return target.getSurfaceSize();
    }

    @Override
    public androidx.media3.common.text.CueGroup getCurrentCues() {
        return target.getCurrentCues();
    }

    @Override
    public androidx.media3.common.DeviceInfo getDeviceInfo() {
        return target.getDeviceInfo();
    }

    @Override
    public int getDeviceVolume() {
        return target.getDeviceVolume();
    }

    @Override
    public boolean isDeviceMuted() {
        return target.isDeviceMuted();
    }

    @Override
    public void setDeviceVolume(int p0) {
        target.setDeviceVolume(p0);
    }

    @Override
    public void setDeviceVolume(int p0, int p1) {
        target.setDeviceVolume(p0, p1);
    }

    @Override
    public void increaseDeviceVolume() {
        target.increaseDeviceVolume();
    }

    @Override
    public void increaseDeviceVolume(int p0) {
        target.increaseDeviceVolume(p0);
    }

    @Override
    public void decreaseDeviceVolume() {
        target.decreaseDeviceVolume();
    }

    @Override
    public void decreaseDeviceVolume(int p0) {
        target.decreaseDeviceVolume(p0);
    }

    @Override
    public void setDeviceMuted(boolean p0) {
        target.setDeviceMuted(p0);
    }

    @Override
    public void setDeviceMuted(boolean p0, int p1) {
        target.setDeviceMuted(p0, p1);
    }

    @Override
    public void setAudioAttributes(androidx.media3.common.AudioAttributes p0, boolean p1) {
        target.setAudioAttributes(p0, p1);
    }

}