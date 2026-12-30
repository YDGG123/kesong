#import "KesongAudioTap.h"

#import <MediaToolbox/MediaToolbox.h>
#include <atomic>
#include <cmath>
#include <cstring>

#include "kesong_dsp.h"

namespace {

struct KesongAudioTapState {
    KsDsp *dsp = nullptr;
    int channels = 0;
    int sampleRate = 0;
};

std::atomic<KesongAudioTapState *> gActiveState{nullptr};

void tapInit(MTAudioProcessingTapRef tap, void *clientInfo, void **tapStorageOut) {
    (void)tap;
    *tapStorageOut = clientInfo;
}

void tapFinalize(MTAudioProcessingTapRef tap) {
    auto *state = static_cast<KesongAudioTapState *>(MTAudioProcessingTapGetStorage(tap));
    if (state == nullptr) return;
    KesongAudioTapState *expected = state;
    gActiveState.compare_exchange_strong(expected, nullptr);
    if (state->dsp != nullptr) {
        ks_dsp_destroy(state->dsp);
        state->dsp = nullptr;
    }
    delete state;
}

void tapPrepare(
    MTAudioProcessingTapRef tap,
    CMItemCount maxFrames,
    const AudioStreamBasicDescription *processingFormat) {
    (void)maxFrames;
    auto *state = static_cast<KesongAudioTapState *>(MTAudioProcessingTapGetStorage(tap));
    if (state == nullptr || processingFormat == nullptr) return;
    if (state->dsp != nullptr) {
        ks_dsp_destroy(state->dsp);
        state->dsp = nullptr;
    }
    KesongAudioTapState *expected = state;
    gActiveState.compare_exchange_strong(expected, nullptr);

    const AudioStreamBasicDescription &asbd = *processingFormat;
    const bool isFloat = (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0;
    const int channels = static_cast<int>(asbd.mChannelsPerFrame);
    if (!isFloat || asbd.mFormatID != kAudioFormatLinearPCM || channels < 1 || channels > 2 ||
        asbd.mSampleRate < 32000 || asbd.mSampleRate > 384000) {
        return;
    }
    KsDsp *dsp = ks_dsp_create(static_cast<float>(asbd.mSampleRate), channels);
    if (dsp == nullptr) return;
    state->dsp = dsp;
    state->channels = channels;
    state->sampleRate = static_cast<int>(asbd.mSampleRate);
    gActiveState.store(state);
}

void tapUnprepare(MTAudioProcessingTapRef tap) {
    auto *state = static_cast<KesongAudioTapState *>(MTAudioProcessingTapGetStorage(tap));
    if (state == nullptr) return;
    KesongAudioTapState *expected = state;
    gActiveState.compare_exchange_strong(expected, nullptr);
    if (state->dsp != nullptr) {
        ks_dsp_destroy(state->dsp);
        state->dsp = nullptr;
    }
}

void tapProcess(
    MTAudioProcessingTapRef tap,
    CMItemCount numberFrames,
    MTAudioProcessingTapFlags flags,
    AudioBufferList *bufferListInOut,
    CMItemCount *numberFramesOut,
    MTAudioProcessingTapFlags *flagsOut) {
    (void)flags;
    if (numberFramesOut != nullptr) *numberFramesOut = 0;
    if (flagsOut != nullptr) *flagsOut = 0;
    if (bufferListInOut == nullptr) return;

    CMItemCount frames = 0;
    OSStatus status = MTAudioProcessingTapGetSourceAudio(
        tap, numberFrames, bufferListInOut, flagsOut, nullptr, &frames);
    if (status != noErr || frames <= 0) return;

    auto *state = static_cast<KesongAudioTapState *>(MTAudioProcessingTapGetStorage(tap));
    if (state == nullptr || state->dsp == nullptr || bufferListInOut->mNumberBuffers == 0) {
        if (numberFramesOut != nullptr) *numberFramesOut = frames;
        return;
    }

    AudioBufferList *abl = bufferListInOut;
    const UInt32 bufferCount = abl->mNumberBuffers;
    if (bufferCount == 1) {
        AudioBuffer *buffer = &abl->mBuffers[0];
        if (buffer->mData == nullptr) {
            if (numberFramesOut != nullptr) *numberFramesOut = frames;
            return;
        }
        auto *samples = static_cast<float *>(buffer->mData);
        if (buffer->mNumberChannels >= 2 && state->channels == 2) {
            ks_dsp_process_f32_interleaved(
                state->dsp, samples, samples, static_cast<int>(frames));
        } else if (buffer->mNumberChannels == 1 && state->channels == 1) {
            ks_dsp_process_f32_interleaved(
                state->dsp, samples, samples, static_cast<int>(frames));
        } else if (buffer->mNumberChannels == 1 && state->channels == 2) {
            // 不可预期的单声道布局：保持透传，不冒险按错声道解释。
        }
    } else if (bufferCount >= 2 && state->channels == 2) {
        AudioBuffer *left = &abl->mBuffers[0];
        AudioBuffer *right = &abl->mBuffers[1];
        if (left->mData != nullptr && right->mData != nullptr) {
            float *planes[2] = {
                static_cast<float *>(left->mData),
                static_cast<float *>(right->mData),
            };
            ks_dsp_process_f32_planar(
                state->dsp, planes, planes, 2, static_cast<int>(frames));
        }
    }
    if (numberFramesOut != nullptr) *numberFramesOut = frames;
}

}  // namespace

extern "C" bool KesongAttachAudioTap(AVPlayerItem *item) {
    if (item == nil) return false;

    AVAssetTrack *track = nil;
    for (AVPlayerItemTrack *playerTrack in item.tracks) {
        AVAssetTrack *candidate = playerTrack.assetTrack;
        if (candidate != nil && [candidate.mediaType isEqualToString:AVMediaTypeAudio]) {
            track = candidate;
            break;
        }
    }
    if (track == nil) {
        NSArray<AVAssetTrack *> *tracks = [item.asset tracksWithMediaType:AVMediaTypeAudio];
        track = tracks.firstObject;
    }
    if (track == nil) return false;

    KesongAudioTapState *state = new KesongAudioTapState();
    MTAudioProcessingTapCallbacks callbacks;
    callbacks.version = kMTAudioProcessingTapCallbacksVersion_0;
    callbacks.clientInfo = state;
    callbacks.init = tapInit;
    callbacks.finalize = tapFinalize;
    callbacks.prepare = tapPrepare;
    callbacks.unprepare = tapUnprepare;
    callbacks.process = tapProcess;

    MTAudioProcessingTapRef tap = nullptr;
    OSStatus status = MTAudioProcessingTapCreate(
        kCFAllocatorDefault,
        &callbacks,
        kMTAudioProcessingTapCreationFlag_PostEffects,
        &tap);
    if (status != noErr || tap == nullptr) {
        delete state;
        return false;
    }

    AVMutableAudioMixInputParameters *params =
        [AVMutableAudioMixInputParameters audioMixInputParametersWithTrack:track];
    params.audioTapProcessor = tap;
    AVMutableAudioMix *mix = [AVMutableAudioMix audioMix];
    mix.inputParameters = @[params];
    item.audioMix = mix;
    CFRelease(tap);
    return true;
}

extern "C" bool KesongAudioTapIsAttached(void) {
    return gActiveState.load() != nullptr;
}

extern "C" void KesongDspSetTarget(
    int revision,
    bool enabled,
    bool autoPreamp,
    bool limiter,
    double preampDb,
    const double *bands,
    double bassDb,
    double trebleDb,
    double stereoWidth,
    bool autoEqEnabled,
    double autoEqPreampDb,
    const int32_t *autoEqTypes,
    const double *autoEqFcHz,
    const double *autoEqGainDb,
    const double *autoEqQ,
    int autoEqFilterCount) {
    KsDspParams params;
    ks_dsp_default_params(&params);
    params.revision = static_cast<uint32_t>(revision);
    params.enabled = enabled ? 1 : 0;
    params.auto_preamp = autoPreamp ? 1 : 0;
    params.limiter = limiter ? 1 : 0;
    params.preamp_db = preampDb;
    if (bands != nullptr) {
        std::memcpy(params.bands_db, bands, sizeof(double) * KS_DSP_BAND_COUNT);
    }
    params.bass_db = bassDb;
    params.treble_db = trebleDb;
    params.stereo_width = stereoWidth;
    params.auto_eq.enabled = autoEqEnabled ? 1 : 0;
    params.auto_eq.preamp_db = autoEqPreampDb;
    int count = autoEqFilterCount;
    if (count < 0) count = 0;
    if (count > KS_DSP_MAX_AUTOEQ_SEGMENTS) count = KS_DSP_MAX_AUTOEQ_SEGMENTS;
    params.auto_eq.filter_count = static_cast<uint8_t>(count);
    for (int i = 0; i < count; ++i) {
        if (autoEqTypes != nullptr) {
            const int32_t t = autoEqTypes[i];
            params.auto_eq.types[i] = (t >= 1 && t <= 3) ? static_cast<uint8_t>(t) : 0;
        }
        if (autoEqFcHz != nullptr) params.auto_eq.fc_hz[i] = autoEqFcHz[i];
        if (autoEqGainDb != nullptr) params.auto_eq.gain_db[i] = autoEqGainDb[i];
        if (autoEqQ != nullptr) params.auto_eq.q[i] = autoEqQ[i];
    }
    ks_dsp_set_target(&params);
}
