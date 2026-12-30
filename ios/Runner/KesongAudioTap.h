#ifndef KesongAudioTap_h
#define KesongAudioTap_h

#import <AVFoundation/AVFoundation.h>
#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// 给播放器 item 挂上 MTAudioProcessingTap（内部取音频轨与 audioMix）；格式不支持时返回 false。
bool KesongAttachAudioTap(AVPlayerItem *item);

/// 当前是否有已 Prepare 成功的 tap 在实时处理。
bool KesongAudioTapIsAttached(void);

/// 写入共享 C++ DSP 核的全局参数目标；bands 需指向 10 个 double。
/// autoEqTypes 为 10 个 int32（0=off 1=PK 2=LSC 3=HSC），其余 AutoEq 数组长度同样为 10。
void KesongDspSetTarget(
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
    int autoEqFilterCount);

#ifdef __cplusplus
}
#endif

#endif /* KesongAudioTap_h */
