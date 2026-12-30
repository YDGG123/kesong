#include "kesong_dsp.h"

#include <atomic>
#include <cmath>
#include <cstring>
#include <new>

namespace {

constexpr double kPi = 3.14159265358979323846;
constexpr double kBandFreqs[KS_DSP_BAND_COUNT] = {
    31.0, 62.0, 125.0, 250.0, 500.0, 1000.0, 2000.0, 4000.0, 8000.0, 16000.0,
};
constexpr double kBandQ = 1.4142135623730951;
constexpr double kBassFreq = 100.0;
constexpr double kTrebleFreq = 10000.0;
constexpr double kShelfSlope = 1.0;
constexpr double kLimiterCeiling = 0.9440608762859234; /* -0.5 dBFS */
constexpr double kGainSmoothSeconds = 0.020;
constexpr double kMixSmoothSeconds = 0.015;
constexpr double kLimiterMixSmoothSeconds = 0.020;
constexpr double kWidthSmoothSeconds = 0.020;
constexpr double kAutoEqCrossfadeSeconds = 0.025;
constexpr int kMaxBlockFrames = 64;

struct Biquad {
    double b0, b1, b2, a1, a2;
    double z1[2], z2[2];
    double gain_db;
};

struct AutoEqBank {
    Biquad filters[KS_DSP_MAX_AUTOEQ_SEGMENTS];
    int filter_count;
    bool enabled;
    double preamp_db;
    double preamp_lin;
};

struct Snapshot {
    KsDspParams params;
    bool valid;
};

/* 单写者 seqlock：主线程写 g_params，音频线程只读拷贝，不拿锁。 */
std::atomic<uint32_t> g_seq(0);
KsDspParams g_params;

void clamp_params(KsDspParams *p) {
    if (!std::isfinite(p->preamp_db)) p->preamp_db = 0.0;
    p->preamp_db = std::fmax(-12.0, std::fmin(6.0, p->preamp_db));
    for (int i = 0; i < KS_DSP_BAND_COUNT; ++i) {
        if (!std::isfinite(p->bands_db[i])) p->bands_db[i] = 0.0;
        p->bands_db[i] = std::fmax(-12.0, std::fmin(12.0, p->bands_db[i]));
    }
    if (!std::isfinite(p->bass_db)) p->bass_db = 0.0;
    p->bass_db = std::fmax(-12.0, std::fmin(12.0, p->bass_db));
    if (!std::isfinite(p->treble_db)) p->treble_db = 0.0;
    p->treble_db = std::fmax(-12.0, std::fmin(12.0, p->treble_db));
    if (!std::isfinite(p->stereo_width)) p->stereo_width = 1.0;
    p->stereo_width = std::fmax(0.0, std::fmin(1.5, p->stereo_width));
    p->enabled = p->enabled ? 1 : 0;
    p->auto_preamp = p->auto_preamp ? 1 : 0;
    p->limiter = p->limiter ? 1 : 0;
    KsDspAutoEqParams *ae = &p->auto_eq;
    ae->enabled = ae->enabled ? 1 : 0;
    if (ae->filter_count > KS_DSP_MAX_AUTOEQ_SEGMENTS) {
        ae->filter_count = KS_DSP_MAX_AUTOEQ_SEGMENTS;
    }
    if (!std::isfinite(ae->preamp_db)) ae->preamp_db = 0.0;
    ae->preamp_db = std::fmax(-24.0, std::fmin(0.0, ae->preamp_db));
    for (int i = 0; i < KS_DSP_MAX_AUTOEQ_SEGMENTS; ++i) {
        uint8_t type = ae->types[i];
        if (type > 3) type = 0;
        ae->types[i] = type;
        if (!std::isfinite(ae->fc_hz[i])) ae->fc_hz[i] = 1000.0;
        ae->fc_hz[i] = std::fmax(20.0, std::fmin(20000.0, ae->fc_hz[i]));
        if (!std::isfinite(ae->gain_db[i])) ae->gain_db[i] = 0.0;
        ae->gain_db[i] = std::fmax(-18.0, std::fmin(18.0, ae->gain_db[i]));
        if (!std::isfinite(ae->q[i])) ae->q[i] = 0.7071067811865476;
        ae->q[i] = std::fmax(0.1, std::fmin(20.0, ae->q[i]));
    }
}

Snapshot load_snapshot() {
    Snapshot out;
    for (int attempt = 0; attempt < 16; ++attempt) {
        const uint32_t s1 = g_seq.load(std::memory_order_acquire);
        if (s1 & 1u) continue;
        out.params = g_params;
        std::atomic_thread_fence(std::memory_order_acquire);
        const uint32_t s2 = g_seq.load(std::memory_order_acquire);
        if (s1 == s2) {
            out.valid = s1 != 0;
            return out;
        }
    }
    out.params = g_params;
    out.valid = true;
    return out;
}

double clamp_freq(double fc, double fs) {
    const double max_fc = fs * 0.45;
    if (fc > max_fc) return max_fc;
    if (fc < 1.0) return 1.0;
    return fc;
}

void compute_coefficients_for_slot(Biquad *bq, int type, double fc, double gain,
                                   double q, double slope, double fs) {
    if (type == 0) {
        ks_dsp_compute_peaking(clamp_freq(fc, fs), q, gain, fs,
                               &bq->b0, &bq->b1, &bq->b2, &bq->a1, &bq->a2);
    } else {
        ks_dsp_compute_shelf(type == 2 ? 1 : 0, clamp_freq(fc, fs), gain, slope, fs,
                             &bq->b0, &bq->b1, &bq->b2, &bq->a1, &bq->a2);
    }
    bq->gain_db = gain;
}

/* 将 AutoEq / EqualizerAPO 的 shelf Q 换算为 RBJ shelf slope，
 * 使 ks_dsp_compute_shelf 得到的 alpha 与 alpha=sin(w0)/(2Q) 一致。 */
double shelf_slope_from_q(double q, double gain_db) {
    const double A = std::pow(10.0, gain_db / 40.0);
    const double denom = A + 1.0 / A;
    const double inv_s = 1.0 + (1.0 / (q * q) - 2.0) / denom;
    if (!(inv_s > 1e-6) || !std::isfinite(inv_s)) return 1.0;
    return 1.0 / inv_s;
}

void compute_autoeq_coefficients(Biquad *bq, int type, double fc, double gain_db,
                                 double q, double fs) {
    bq->gain_db = gain_db;
    const double safe_fc = clamp_freq(fc, fs);
    if (type == 1) {
        ks_dsp_compute_peaking(safe_fc, q, gain_db, fs,
                               &bq->b0, &bq->b1, &bq->b2, &bq->a1, &bq->a2);
    } else {
        ks_dsp_compute_shelf(type == 3 ? 1 : 0, safe_fc, gain_db,
                             shelf_slope_from_q(q, gain_db), fs,
                             &bq->b0, &bq->b1, &bq->b2, &bq->a1, &bq->a2);
    }
}

void configure_autoeq_bank(AutoEqBank *bank, const KsDspAutoEqParams &ae, double fs) {
    std::memset(bank, 0, sizeof(*bank));
    bank->enabled = ae.enabled != 0;
    bank->preamp_db = ae.preamp_db;
    bank->preamp_lin = std::pow(10.0, ae.preamp_db / 20.0);
    int count = ae.filter_count;
    if (count > KS_DSP_MAX_AUTOEQ_SEGMENTS) count = KS_DSP_MAX_AUTOEQ_SEGMENTS;
    int out = 0;
    for (int i = 0; i < count; ++i) {
        const int type = ae.types[i];
        if (type < 1 || type > 3) continue;
        compute_autoeq_coefficients(&bank->filters[out], type, ae.fc_hz[i],
                                    ae.gain_db[i], ae.q[i], fs);
        ++out;
    }
    bank->filter_count = out;
}

bool autoeq_params_equal(const KsDspAutoEqParams &a, const KsDspAutoEqParams &b) {
    if (a.enabled != b.enabled || a.filter_count != b.filter_count ||
        std::fabs(a.preamp_db - b.preamp_db) > 1e-12) {
        return false;
    }
    for (int i = 0; i < KS_DSP_MAX_AUTOEQ_SEGMENTS; ++i) {
        if (a.types[i] != b.types[i] ||
            std::fabs(a.fc_hz[i] - b.fc_hz[i]) > 1e-9 ||
            std::fabs(a.gain_db[i] - b.gain_db[i]) > 1e-9 ||
            std::fabs(a.q[i] - b.q[i]) > 1e-9) {
            return false;
        }
    }
    return true;
}

void reset_biquad_state(Biquad *bq) {
    bq->z1[0] = bq->z1[1] = 0.0;
    bq->z2[0] = bq->z2[1] = 0.0;
}

inline float flush_denormal(float x) {
    return std::fabs(x) < 1e-20f ? 0.0f : x;
}

inline double flush_state(double x) {
    return std::fabs(x) < 1e-20 ? 0.0 : x;
}

inline float process_biquad(Biquad *bq, float x, int ch) {
    const double in = static_cast<double>(x);
    const double out = bq->b0 * in + bq->z1[ch];
    bq->z1[ch] = flush_state(bq->b1 * in - bq->a1 * out + bq->z2[ch]);
    bq->z2[ch] = flush_state(bq->b2 * in - bq->a2 * out);
    return static_cast<float>(out);
}

inline float process_autoeq_bank(AutoEqBank *bank, float x, int ch) {
    if (!bank->enabled) return x;
    float sample = flush_denormal(
        static_cast<float>(static_cast<double>(x) * bank->preamp_lin));
    for (int i = 0; i < bank->filter_count; ++i) {
        sample = process_biquad(&bank->filters[i], sample, ch);
    }
    return sample;
}


inline double advance_linear(double cur, double target, double step) {
    const double diff = target - cur;
    if (std::fabs(diff) <= step) return target;
    return cur + (diff > 0.0 ? step : -step);
}

inline double effective_preamp_db(const KsDspParams &p, double max_gain) {
    const double auto_db = p.auto_preamp ? -std::fmax(0.0, max_gain) : 0.0;
    return std::fmax(-24.0, std::fmin(12.0, p.preamp_db + auto_db));
}

}  // namespace

struct KsDsp {
    double fs;
    int channels;
    uint32_t params_revision;
    KsDspParams target;

    Biquad bands[KS_DSP_MAX_SEGMENTS]; /* 0..9 PK, 10 bass shelf, 11 treble shelf */
    int band_count;

    AutoEqBank auto_eq_cur;
    AutoEqBank auto_eq_prev;
    bool auto_eq_prev_active;
    double auto_eq_fade_pos;
    KsDspAutoEqParams applied_auto_eq;

    double cur_preamp_db;
    double cur_bands_db[KS_DSP_BAND_COUNT];
    double cur_bass_db;
    double cur_treble_db;
    double cur_width;
    double cur_mix;
    double cur_limiter_mix;

    double limiter_gain;
    double dry[2][kMaxBlockFrames];
    float scratch[2][kMaxBlockFrames];
};

inline float process_autoeq_sample(KsDsp *dsp, float x, int ch, double fade_t) {
    if (!dsp->auto_eq_prev_active) {
        return process_autoeq_bank(&dsp->auto_eq_cur, x, ch);
    }
    const float old_y = process_autoeq_bank(&dsp->auto_eq_prev, x, ch);
    const float new_y = process_autoeq_bank(&dsp->auto_eq_cur, x, ch);
    return static_cast<float>(old_y * (1.0 - fade_t) + new_y * fade_t);
}

extern "C" {

void ks_dsp_compute_peaking(
    double fc, double q, double gain_db, double fs,
    double *b0, double *b1, double *b2, double *a1, double *a2) {
    const double A = std::pow(10.0, gain_db / 40.0);
    const double w0 = 2.0 * kPi * fc / fs;
    const double alpha = std::sin(w0) / (2.0 * q);
    const double cosw = std::cos(w0);
    const double a0 = 1.0 + alpha / A;
    *b0 = (1.0 + alpha * A) / a0;
    *b1 = (-2.0 * cosw) / a0;
    *b2 = (1.0 - alpha * A) / a0;
    *a1 = (-2.0 * cosw) / a0;
    *a2 = (1.0 - alpha / A) / a0;
}

void ks_dsp_compute_shelf(
    int high_shelf, double fc, double gain_db, double slope, double fs,
    double *b0, double *b1, double *b2, double *a1, double *a2) {
    const double A = std::pow(10.0, gain_db / 40.0);
    const double w0 = 2.0 * kPi * fc / fs;
    const double cosw = std::cos(w0);
    const double sinw = std::sin(w0);
    const double S = slope <= 0.0 ? 1.0 : slope;
    const double alpha =
        sinw / 2.0 * std::sqrt((A + 1.0 / A) * (1.0 / S - 1.0) + 2.0);
    const double two_sqrtA_alpha = 2.0 * std::sqrt(A) * alpha;
    double nb0, nb1, nb2, na0, na1, na2;
    if (high_shelf) {
        nb0 = A * ((A + 1.0) + (A - 1.0) * cosw + two_sqrtA_alpha);
        nb1 = -2.0 * A * ((A - 1.0) + (A + 1.0) * cosw);
        nb2 = A * ((A + 1.0) + (A - 1.0) * cosw - two_sqrtA_alpha);
        na0 = (A + 1.0) - (A - 1.0) * cosw + two_sqrtA_alpha;
        na1 = 2.0 * ((A - 1.0) - (A + 1.0) * cosw);
        na2 = (A + 1.0) - (A - 1.0) * cosw - two_sqrtA_alpha;
    } else {
        nb0 = A * ((A + 1.0) - (A - 1.0) * cosw + two_sqrtA_alpha);
        nb1 = 2.0 * A * ((A - 1.0) - (A + 1.0) * cosw);
        nb2 = A * ((A + 1.0) - (A - 1.0) * cosw - two_sqrtA_alpha);
        na0 = (A + 1.0) + (A - 1.0) * cosw + two_sqrtA_alpha;
        na1 = -2.0 * ((A - 1.0) + (A + 1.0) * cosw);
        na2 = (A + 1.0) + (A - 1.0) * cosw - two_sqrtA_alpha;
    }
    *b0 = nb0 / na0;
    *b1 = nb1 / na0;
    *b2 = nb2 / na0;
    *a1 = na1 / na0;
    *a2 = na2 / na0;
}

void ks_dsp_default_params(KsDspParams *params) {
    if (!params) return;
    std::memset(params, 0, sizeof(*params));
    params->enabled = 0;
    params->auto_preamp = 1;
    params->limiter = 1;
    params->stereo_width = 1.0;
}

uint32_t ks_dsp_set_target(const KsDspParams *params) {
    if (!params) return 0;
    KsDspParams copy = *params;
    clamp_params(&copy);
    const uint32_t base = g_seq.load(std::memory_order_relaxed) & ~1u;
    g_seq.store(base + 1u, std::memory_order_release); /* odd: writing */
    g_params = copy;
    g_seq.store(base + 2u, std::memory_order_release);
    return copy.revision;
}

void ks_dsp_get_target(KsDspParams *out) {
    if (!out) return;
    *out = load_snapshot().params;
}

static void apply_target_immediate(KsDsp *dsp, const KsDspParams &p) {
    dsp->target = p;
    dsp->params_revision = p.revision;
    double max_gain = 0.0;
    for (int i = 0; i < KS_DSP_BAND_COUNT; ++i) {
        dsp->cur_bands_db[i] = p.bands_db[i];
        if (p.bands_db[i] > max_gain) max_gain = p.bands_db[i];
    }
    dsp->cur_bass_db = p.bass_db;
    if (p.bass_db > max_gain) max_gain = p.bass_db;
    dsp->cur_treble_db = p.treble_db;
    if (p.treble_db > max_gain) max_gain = p.treble_db;
    dsp->cur_preamp_db = effective_preamp_db(p, max_gain);
    dsp->cur_width = p.stereo_width;
    dsp->cur_mix = p.enabled ? 1.0 : 0.0;
    dsp->cur_limiter_mix = p.limiter ? 1.0 : 0.0;
    dsp->limiter_gain = 1.0;
    configure_autoeq_bank(&dsp->auto_eq_cur, p.auto_eq, dsp->fs);
    std::memset(&dsp->auto_eq_prev, 0, sizeof(dsp->auto_eq_prev));
    dsp->auto_eq_prev_active = false;
    dsp->auto_eq_fade_pos = 1.0;
    dsp->applied_auto_eq = p.auto_eq;
    for (int i = 0; i < dsp->band_count; ++i) {
        const int type = i < KS_DSP_BAND_COUNT ? 0 : (i == KS_DSP_BAND_COUNT ? 1 : 2);
        const double fc = i < KS_DSP_BAND_COUNT
                              ? kBandFreqs[i]
                              : (i == KS_DSP_BAND_COUNT ? kBassFreq : kTrebleFreq);
        const double q = i < KS_DSP_BAND_COUNT ? kBandQ : 0.7071067811865476;
        const double gain = i < KS_DSP_BAND_COUNT
                                ? dsp->cur_bands_db[i]
                                : (i == KS_DSP_BAND_COUNT ? dsp->cur_bass_db : dsp->cur_treble_db);
        compute_coefficients_for_slot(&dsp->bands[i], type, fc, gain, q, kShelfSlope, dsp->fs);
    }
}

void ks_dsp_reset(KsDsp *dsp) {
    if (!dsp) return;
    for (int i = 0; i < dsp->band_count; ++i) reset_biquad_state(&dsp->bands[i]);
    const Snapshot snap = load_snapshot();
    if (snap.valid) {
        apply_target_immediate(dsp, snap.params);
    } else {
        apply_target_immediate(dsp, dsp->target);
    }
}

KsDsp *ks_dsp_create(float sample_rate, int channels) {
    if (!(sample_rate >= 32000.0f && sample_rate <= 384000.0f)) return nullptr;
    if (channels != 1 && channels != 2) return nullptr;
    KsDsp *dsp = new (std::nothrow) KsDsp();
    if (!dsp) return nullptr;
    std::memset(dsp, 0, sizeof(*dsp));
    dsp->fs = static_cast<double>(sample_rate);
    dsp->channels = channels;
    dsp->band_count = KS_DSP_BAND_COUNT + 2;
    ks_dsp_default_params(&dsp->target);
    for (int i = 0; i < dsp->band_count; ++i) {
        const int type = i < KS_DSP_BAND_COUNT ? 0 : (i == KS_DSP_BAND_COUNT ? 1 : 2);
        const double fc = i < KS_DSP_BAND_COUNT
                              ? kBandFreqs[i]
                              : (i == KS_DSP_BAND_COUNT ? kBassFreq : kTrebleFreq);
        const double q = i < KS_DSP_BAND_COUNT ? kBandQ : 0.7071067811865476;
        compute_coefficients_for_slot(&dsp->bands[i], type, fc, 0.0, q, kShelfSlope, dsp->fs);
    }
    ks_dsp_reset(dsp);
    return dsp;
}

void ks_dsp_destroy(KsDsp *dsp) { delete dsp; }

static void sync_autoeq_target(KsDsp *dsp) {
    const KsDspAutoEqParams &next = dsp->target.auto_eq;
    if (autoeq_params_equal(next, dsp->applied_auto_eq)) return;
    const bool next_enabled = next.enabled != 0;
    if (!dsp->auto_eq_cur.enabled && !next_enabled) {
        configure_autoeq_bank(&dsp->auto_eq_cur, next, dsp->fs);
        dsp->auto_eq_prev_active = false;
        dsp->auto_eq_fade_pos = 1.0;
        dsp->applied_auto_eq = next;
        return;
    }
    dsp->auto_eq_prev = dsp->auto_eq_cur;
    configure_autoeq_bank(&dsp->auto_eq_cur, next, dsp->fs);
    dsp->auto_eq_prev_active = true;
    dsp->auto_eq_fade_pos = 0.0;
    dsp->applied_auto_eq = next;
}

static void refresh_target(KsDsp *dsp) {
    const Snapshot snap = load_snapshot();
    if (!snap.valid) return;
    if (snap.params.revision == dsp->params_revision) return;
    if (dsp->params_revision == 0) {
        apply_target_immediate(dsp, snap.params);
        return;
    }
    dsp->target = snap.params;
    dsp->params_revision = snap.params.revision;
    sync_autoeq_target(dsp);
}

static void advance_smooth(KsDsp *dsp, int frames) {
    const double dt = static_cast<double>(frames) / dsp->fs;
    /* 线性斜坡：满量程 24 dB 在 20 ms 内走完，其余参数按各自满量程同比例缩放。 */
    const double db_step = dt / kGainSmoothSeconds * 24.0;
    const double mix_step = dt / kMixSmoothSeconds;
    const double width_step = dt / kWidthSmoothSeconds * 1.5;
    const double limiter_mix_step = dt / kLimiterMixSmoothSeconds;

    const KsDspParams &p = dsp->target;
    double max_gain = 0.0;
    bool changed = false;
    for (int i = 0; i < KS_DSP_BAND_COUNT; ++i) {
        const double next = advance_linear(dsp->cur_bands_db[i], p.bands_db[i], db_step);
        if (std::fabs(next - dsp->cur_bands_db[i]) > 1e-9) changed = true;
        dsp->cur_bands_db[i] = next;
        if (next > max_gain) max_gain = next;
    }
    {
        const double next = advance_linear(dsp->cur_bass_db, p.bass_db, db_step);
        if (std::fabs(next - dsp->cur_bass_db) > 1e-9) changed = true;
        dsp->cur_bass_db = next;
        if (next > max_gain) max_gain = next;
    }
    {
        const double next = advance_linear(dsp->cur_treble_db, p.treble_db, db_step);
        if (std::fabs(next - dsp->cur_treble_db) > 1e-9) changed = true;
        dsp->cur_treble_db = next;
        if (next > max_gain) max_gain = next;
    }
    const double target_preamp = effective_preamp_db(p, max_gain);
    {
        const double next = advance_linear(dsp->cur_preamp_db, target_preamp, db_step);
        if (std::fabs(next - dsp->cur_preamp_db) > 1e-9) changed = true;
        dsp->cur_preamp_db = next;
    }
    dsp->cur_mix = advance_linear(dsp->cur_mix, p.enabled ? 1.0 : 0.0, mix_step);
    dsp->cur_width = advance_linear(dsp->cur_width, p.stereo_width, width_step);
    dsp->cur_limiter_mix =
        advance_linear(dsp->cur_limiter_mix, p.limiter ? 1.0 : 0.0, limiter_mix_step);

    if (!changed) return;
    for (int i = 0; i < KS_DSP_BAND_COUNT; ++i) {
        const double g = dsp->cur_bands_db[i];
        if (std::fabs(g - dsp->bands[i].gain_db) > 0.0001) {
            compute_coefficients_for_slot(&dsp->bands[i], 0, kBandFreqs[i], g,
                                           kBandQ, kShelfSlope, dsp->fs);
        }
    }
    if (std::fabs(dsp->cur_bass_db - dsp->bands[KS_DSP_BAND_COUNT].gain_db) > 0.0001) {
        compute_coefficients_for_slot(&dsp->bands[KS_DSP_BAND_COUNT], 1, kBassFreq,
                                       dsp->cur_bass_db, 0.7071067811865476,
                                       kShelfSlope, dsp->fs);
    }
    if (std::fabs(dsp->cur_treble_db - dsp->bands[KS_DSP_BAND_COUNT + 1].gain_db) > 0.0001) {
        compute_coefficients_for_slot(&dsp->bands[KS_DSP_BAND_COUNT + 1], 2, kTrebleFreq,
                                       dsp->cur_treble_db, 0.7071067811865476,
                                       kShelfSlope, dsp->fs);
    }
}

static void process_chunk_planar(KsDsp *dsp, float *const *io, int frames) {
    if (frames > kMaxBlockFrames) frames = kMaxBlockFrames;
    refresh_target(dsp);
    advance_smooth(dsp, frames);

    const double preamp_lin = std::pow(10.0, dsp->cur_preamp_db / 20.0);
    const double mix = dsp->cur_mix;
    const double limiter_mix = dsp->cur_limiter_mix;
    const double width = dsp->cur_width;
    const double attack_coef = 1.0 - std::exp(-1.0 / (0.0005 * dsp->fs));
    const double release_coef = 1.0 - std::exp(-1.0 / (0.080 * dsp->fs));
    const int ch = dsp->channels;
    const bool auto_eq_fading = dsp->auto_eq_prev_active;
    const double auto_eq_fade_step =
        auto_eq_fading ? 1.0 / (kAutoEqCrossfadeSeconds * dsp->fs) : 0.0;

    for (int i = 0; i < frames; ++i) {
        for (int c = 0; c < ch; ++c) {
            dsp->dry[c][i] = io[c][i];
        }
        const double fade_t = auto_eq_fading
            ? std::fmin(1.0, dsp->auto_eq_fade_pos + (i + 1) * auto_eq_fade_step)
            : 1.0;
        for (int c = 0; c < ch; ++c) {
            float auto_eq_out = process_autoeq_sample(dsp, io[c][i], c, fade_t);
            const double x = static_cast<double>(auto_eq_out) * preamp_lin;
            float sample = flush_denormal(static_cast<float>(x));
            for (int b = 0; b < dsp->band_count; ++b) {
                sample = process_biquad(&dsp->bands[b], sample, c);
            }
            dsp->scratch[c][i] = sample;
        }
        if (ch == 2) {
            const float l = dsp->scratch[0][i];
            const float r = dsp->scratch[1][i];
            const float mid = 0.5f * (l + r);
            const float side = 0.5f * (l - r) * static_cast<float>(width);
            dsp->scratch[0][i] = mid + side;
            dsp->scratch[1][i] = mid - side;
        }
        float peak = 0.0f;
        for (int c = 0; c < ch; ++c) {
            const float a = std::fabs(dsp->scratch[c][i]);
            if (a > peak) peak = a;
        }
        const double desired = peak > kLimiterCeiling ? kLimiterCeiling / peak : 1.0;
        const double coef = desired < dsp->limiter_gain ? attack_coef : release_coef;
        dsp->limiter_gain += (desired - dsp->limiter_gain) * coef;
        if (dsp->limiter_gain > 1.0) dsp->limiter_gain = 1.0;
        if (dsp->limiter_gain < 0.0) dsp->limiter_gain = 0.0;

        for (int c = 0; c < ch; ++c) {
            const double raw = dsp->scratch[c][i];
            double limited = raw * dsp->limiter_gain;
            if (limited > kLimiterCeiling) limited = kLimiterCeiling;
            else if (limited < -kLimiterCeiling) limited = -kLimiterCeiling;
            const double wet = limited * limiter_mix + raw * (1.0 - limiter_mix);
            const double out = wet * mix + dsp->dry[c][i] * (1.0 - mix);
            io[c][i] = flush_denormal(static_cast<float>(out));
        }
    }
    if (auto_eq_fading) {
        dsp->auto_eq_fade_pos = std::fmin(
            1.0, dsp->auto_eq_fade_pos + frames * auto_eq_fade_step);
        if (dsp->auto_eq_fade_pos >= 1.0) {
            dsp->auto_eq_prev_active = false;
        }
    }
}

void ks_dsp_process_f32_planar(
    KsDsp *dsp, float *const *input, float *const *output, int channels, int frames) {
    if (!dsp || !input || !output || frames <= 0) return;
    if (channels != dsp->channels) {
        for (int c = 0; c < channels; ++c) {
            if (input[c] != output[c]) std::memmove(output[c], input[c], sizeof(float) * frames);
        }
        return;
    }
    int pos = 0;
    while (pos < frames) {
        const int n = frames - pos > kMaxBlockFrames ? kMaxBlockFrames : frames - pos;
        float *buf[2] = {nullptr, nullptr};
        for (int c = 0; c < channels; ++c) {
            if (input[c] != output[c]) {
                std::memcpy(output[c] + pos, input[c] + pos, sizeof(float) * n);
            }
            buf[c] = output[c] + pos;
        }
        process_chunk_planar(dsp, buf, n);
        pos += n;
    }
}

void ks_dsp_process_f32_interleaved(
    KsDsp *dsp, const float *input, float *output, int frames) {
    if (!dsp || !input || !output || frames <= 0) return;
    const int ch = dsp->channels;
    int pos = 0;
    while (pos < frames) {
        const int n = frames - pos > kMaxBlockFrames ? kMaxBlockFrames : frames - pos;
        float buf[2][kMaxBlockFrames];
        float *ptrs[2] = {buf[0], buf[1]};
        for (int i = 0; i < n; ++i) {
            for (int c = 0; c < ch; ++c) {
                buf[c][i] = input[(pos + i) * ch + c];
            }
        }
        process_chunk_planar(dsp, ptrs, n);
        for (int i = 0; i < n; ++i) {
            for (int c = 0; c < ch; ++c) {
                output[(pos + i) * ch + c] = buf[c][i];
            }
        }
        pos += n;
    }
}

static float i16_to_float(int16_t v) { return static_cast<float>(v) / 32768.0f; }

static int16_t float_to_i16(float v) {
    if (!(v == v)) return 0;
    if (v >= 1.0f) return 32767;
    if (v <= -1.0f) return -32768;
    return static_cast<int16_t>(std::lrintf(v * 32768.0f));
}

void ks_dsp_process_i16_interleaved(
    KsDsp *dsp, const int16_t *input, int16_t *output, int frames) {
    if (!dsp || !input || !output || frames <= 0) return;
    const int ch = dsp->channels;
    int pos = 0;
    while (pos < frames) {
        const int n = frames - pos > kMaxBlockFrames ? kMaxBlockFrames : frames - pos;
        float buf[2][kMaxBlockFrames];
        float *ptrs[2] = {buf[0], buf[1]};
        for (int i = 0; i < n; ++i) {
            for (int c = 0; c < ch; ++c) {
                buf[c][i] = i16_to_float(input[(pos + i) * ch + c]);
            }
        }
        process_chunk_planar(dsp, ptrs, n);
        for (int i = 0; i < n; ++i) {
            for (int c = 0; c < ch; ++c) {
                output[(pos + i) * ch + c] = float_to_i16(buf[c][i]);
            }
        }
        pos += n;
    }
}

void ks_dsp_process_i16_planar(
    KsDsp *dsp, int16_t *const *input, int16_t *const *output, int channels, int frames) {
    if (!dsp || !input || !output || frames <= 0) return;
    if (channels != dsp->channels) {
        for (int c = 0; c < channels; ++c) {
            if (input[c] != output[c]) {
                std::memmove(output[c], input[c], sizeof(int16_t) * frames);
            }
        }
        return;
    }
    const int ch = channels;
    int pos = 0;
    while (pos < frames) {
        const int n = frames - pos > kMaxBlockFrames ? kMaxBlockFrames : frames - pos;
        float buf[2][kMaxBlockFrames];
        float *ptrs[2] = {buf[0], buf[1]};
        for (int i = 0; i < n; ++i) {
            for (int c = 0; c < ch; ++c) {
                buf[c][i] = i16_to_float(input[c][pos + i]);
            }
        }
        process_chunk_planar(dsp, ptrs, n);
        for (int i = 0; i < n; ++i) {
            for (int c = 0; c < ch; ++c) {
                output[c][pos + i] = float_to_i16(buf[c][i]);
            }
        }
        pos += n;
    }
}

}  // extern "C"
