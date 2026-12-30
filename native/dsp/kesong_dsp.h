#ifndef KESONG_DSP_H
#define KESONG_DSP_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define KS_DSP_BAND_COUNT 10
#define KS_DSP_MAX_AUTOEQ_SEGMENTS 10
#define KS_DSP_MAX_SEGMENTS 32
#define KS_DSP_VERSION 2

/* AutoEq 参数滤波级：0=off 1=PK 2=LSC 3=HSC。 */
typedef struct KsDspAutoEqParams {
    uint8_t enabled;
    uint8_t filter_count;
    uint8_t types[KS_DSP_MAX_AUTOEQ_SEGMENTS];
    uint8_t reserved;
    double preamp_db;
    double fc_hz[KS_DSP_MAX_AUTOEQ_SEGMENTS];
    double gain_db[KS_DSP_MAX_AUTOEQ_SEGMENTS];
    double q[KS_DSP_MAX_AUTOEQ_SEGMENTS];
} KsDspAutoEqParams;

typedef struct KsDspParams {
    uint32_t revision;
    uint8_t enabled;
    uint8_t auto_preamp;
    uint8_t limiter;
    uint8_t reserved;
    double preamp_db;
    double bands_db[KS_DSP_BAND_COUNT];
    double bass_db;
    double treble_db;
    double stereo_width;
    KsDspAutoEqParams auto_eq;
} KsDspParams;

typedef struct KsDsp KsDsp;

void ks_dsp_default_params(KsDspParams *params);

/* 主线程单写者写入全局参数快照；返回写入后的 revision。 */
uint32_t ks_dsp_set_target(const KsDspParams *params);

/* 创建 / 销毁处理器。sample_rate 仅支持 32000..384000，channels 仅 1..2。 */
KsDsp *ks_dsp_create(float sample_rate, int channels);
void ks_dsp_destroy(KsDsp *dsp);

/* 清空滤波器状态并立即对齐到当前参数目标（seek / flush / 切歌时调用）。 */
void ks_dsp_reset(KsDsp *dsp);

void ks_dsp_process_f32_interleaved(
    KsDsp *dsp, const float *input, float *output, int frames);
void ks_dsp_process_i16_interleaved(
    KsDsp *dsp, const int16_t *input, int16_t *output, int frames);
void ks_dsp_process_f32_planar(
    KsDsp *dsp, float *const *input, float *const *output, int channels, int frames);
void ks_dsp_process_i16_planar(
    KsDsp *dsp, int16_t *const *input, int16_t *const *output, int channels, int frames);

/* 供主机单测与 V1.1 参数模式复用的 RBJ 系数计算（a0 已归一化）。 */
void ks_dsp_compute_peaking(
    double fc, double q, double gain_db, double fs,
    double *b0, double *b1, double *b2, double *a1, double *a2);
void ks_dsp_compute_shelf(
    int high_shelf, double fc, double gain_db, double slope, double fs,
    double *b0, double *b1, double *b2, double *a1, double *a2);

/* 诊断：本进程当前参数目标。 */
void ks_dsp_get_target(KsDspParams *out);

#ifdef __cplusplus
}
#endif

#endif
