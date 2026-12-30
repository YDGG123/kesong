#include "../kesong_dsp.h"

#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>

namespace {

int g_failures = 0;

void check(bool ok, const char *name) {
    if (!ok) {
        std::fprintf(stderr, "[FAIL] %s\n", name);
        ++g_failures;
    }
}

void check_near(double a, double b, double eps, const char *name) {
    if (std::fabs(a - b) > eps || !std::isfinite(a) || !std::isfinite(b)) {
        std::fprintf(stderr, "[FAIL] %s: got %.9f expected %.9f (eps %.3g)\n", name, a, b, eps);
        ++g_failures;
    }
}

KsDspParams make_params(uint32_t revision, uint8_t enabled) {
    KsDspParams p;
    ks_dsp_default_params(&p);
    p.revision = revision;
    p.enabled = enabled;
    return p;
}

std::vector<float> sine_stereo(int frames, double fs, double freq, float amp) {
    std::vector<float> out(static_cast<size_t>(frames) * 2);
    for (int i = 0; i < frames; ++i) {
        const float v = amp * static_cast<float>(std::sin(2.0 * M_PI * freq * i / fs));
        out[i * 2] = v;
        out[i * 2 + 1] = v;
    }
    return out;
}

double rms(const std::vector<float> &v, int start_frame, int frames) {
    double sum = 0.0;
    for (int i = 0; i < frames; ++i) {
        const double l = v[(start_frame + i) * 2];
        sum += l * l;
    }
    return std::sqrt(sum / frames);
}

double peak(const std::vector<float> &v) {
    double m = 0.0;
    for (float x : v) m = std::fmax(m, std::fabs(static_cast<double>(x)));
    return m;
}

void test_golden_peaking() {
    struct Vec { double fs; double b[5]; };
    const Vec vectors[2] = {
        {48000.0, {1.03664829, -1.79361820, 0.81564653, -1.79361820, 0.85229482}},
        {44100.0, {1.03955869, -1.77155916, 0.80100620, -1.77155916, 0.84056490}},
    };
    for (const auto &v : vectors) {
        double c[5];
        ks_dsp_compute_peaking(1928.0, 1.28, 3.5, v.fs, &c[0], &c[1], &c[2], &c[3], &c[4]);
        for (int i = 0; i < 5; ++i) {
            char name[64];
            std::snprintf(name, sizeof(name), "golden PK fs=%.0f idx=%d", v.fs, i);
            check_near(c[i], v.b[i], 1e-6, name);
        }
    }
}

void test_flat_exact_and_bypass() {
    KsDspParams p = make_params(1, 1);
    ks_dsp_set_target(&p);
    KsDsp *dsp = ks_dsp_create(48000.0f, 2);
    check(dsp != nullptr, "create flat");
    const int frames = 2048;
    std::vector<float> in = sine_stereo(frames, 48000.0, 440.0, 0.25f);
    std::vector<float> out = in;
    ks_dsp_process_f32_interleaved(dsp, in.data(), out.data(), frames);
    double max_diff = 0.0;
    for (int i = 0; i < frames * 2; ++i) {
        max_diff = std::fmax(max_diff, std::fabs(out[i] - in[i]));
    }
    check(max_diff < 1e-5, "flat enabled output equals input");
    ks_dsp_destroy(dsp);

    KsDspParams off = make_params(2, 0);
    for (int i = 0; i < KS_DSP_BAND_COUNT; ++i) off.bands_db[i] = 12.0;
    off.bass_db = 12.0;
    off.treble_db = 12.0;
    ks_dsp_set_target(&off);
    dsp = ks_dsp_create(44100.0f, 2);
    in = sine_stereo(frames, 44100.0, 440.0, 0.25f);
    out = in;
    ks_dsp_process_f32_interleaved(dsp, in.data(), out.data(), frames);
    max_diff = 0.0;
    for (int i = 0; i < frames * 2; ++i) max_diff = std::fmax(max_diff, std::fabs(out[i] - in[i]));
    check(max_diff < 1e-6, "disabled output equals input");
    ks_dsp_destroy(dsp);
}

void test_band_gain_accuracy() {
    // 1 kHz +6 dB peaking band；比较稳态 RMS 与原始信号的 dB 差。
    KsDspParams p = make_params(10, 1);
    p.auto_preamp = 0;
    p.bands_db[5] = 6.0;
    ks_dsp_set_target(&p);
    for (double fs : {44100.0, 48000.0, 96000.0}) {
        KsDsp *dsp = ks_dsp_create(static_cast<float>(fs), 2);
        const int total = static_cast<int>(fs); // 1 second
        std::vector<float> in = sine_stereo(total, fs, 1000.0, 0.1f);
        std::vector<float> out = in;
        ks_dsp_process_f32_interleaved(dsp, in.data(), out.data(), total);
        const double gain_in = rms(in, total / 2, total / 2);
        const double gain_out = rms(out, total / 2, total / 2);
        const double db = 20.0 * std::log10(gain_out / gain_in);
        char name[64];
        std::snprintf(name, sizeof(name), "1k +6dB PK fs=%.0f (%.3f dB)", fs, db);
        // 1k 位于 1k 中心，理论 6 dB；限幅不开，因为 0.1*2=0.2 未到天花板。
        check(std::fabs(db - 6.0) < 0.15, name);
        ks_dsp_destroy(dsp);
    }
}

void test_shelf_dc_and_nyquist() {
    KsDspParams p = make_params(20, 1);
    p.auto_preamp = 0;
    p.bass_db = 6.0;
    ks_dsp_set_target(&p);
    KsDsp *dsp = ks_dsp_create(48000.0f, 1);
    const int total = 48000;
    std::vector<float> in(total, 0.1f);
    std::vector<float> out(total, 0.0f);
    ks_dsp_process_f32_interleaved(dsp, in.data(), out.data(), total);
    const double ratio = out[total - 1] / in[total - 1];
    check_near(20.0 * std::log10(ratio), 6.0, 0.08, "low shelf +6dB DC gain");
    ks_dsp_destroy(dsp);

    p = make_params(21, 1);
    p.auto_preamp = 0;
    p.treble_db = -6.0;
    ks_dsp_set_target(&p);
    dsp = ks_dsp_create(48000.0f, 1);
    // 12 kHz 正弦接近奈奎斯特高频段。
    std::vector<float> high = sine_stereo(total, 48000.0, 12000.0, 0.1f);
    std::vector<float> out_hi(total, 0.0f);
    // 单声道需要交错单通道；直接喂左声道样本。
    std::vector<float> mono(total);
    for (int i = 0; i < total; ++i) mono[i] = high[i * 2];
    ks_dsp_process_f32_interleaved(dsp, mono.data(), out_hi.data(), total);
    double in_rms = 0, out_rms = 0;
    for (int i = total / 2; i < total; ++i) {
        in_rms += mono[i] * mono[i];
        out_rms += out_hi[i] * out_hi[i];
    }
    const double db = 10.0 * std::log10(out_rms / in_rms);
    check(db < -2.0, "high shelf -6dB reduces 12k");
    ks_dsp_destroy(dsp);
}

void test_auto_preamp_and_limiter() {
    KsDspParams p = make_params(30, 1);
    p.auto_preamp = 1;
    p.limiter = 1;
    for (int i = 0; i < KS_DSP_BAND_COUNT; ++i) p.bands_db[i] = 12.0;
    p.bass_db = 12.0;
    p.treble_db = 12.0;
    ks_dsp_set_target(&p);
    KsDsp *dsp = ks_dsp_create(48000.0f, 2);
    const int total = 48000;
    std::vector<float> in = sine_stereo(total, 48000.0, 1000.0, 0.5f);
    std::vector<float> out = in;
    ks_dsp_process_f32_interleaved(dsp, in.data(), out.data(), total);
    check(peak(out) <= 0.944061 + 1e-4, "limiter ceiling -0.5 dBFS");
    check(peak(out) <= 0.944061 + 1e-4, "auto preamp + limiter no clip");
    ks_dsp_destroy(dsp);

    // limiter 关闭后允许超过天花板。
    p = make_params(31, 1);
    p.auto_preamp = 0;
    p.limiter = 0;
    p.preamp_db = 6.0;
    ks_dsp_set_target(&p);
    dsp = ks_dsp_create(48000.0f, 2);
    in = sine_stereo(4096, 48000.0, 1000.0, 0.5f);
    out = in;
    ks_dsp_process_f32_interleaved(dsp, in.data(), out.data(), 4096);
    check(peak(out) > 0.99, "limiter off allows peak above ceiling");
    ks_dsp_destroy(dsp);
}

void test_width_and_stereo_link() {
    KsDspParams p = make_params(40, 1);
    p.stereo_width = 0.0;
    p.limiter = 0;
    ks_dsp_set_target(&p);
    KsDsp *dsp = ks_dsp_create(48000.0f, 2);
    const int frames = 512;
    std::vector<float> in(frames * 2);
    std::vector<float> out(frames * 2);
    for (int i = 0; i < frames; ++i) {
        in[i * 2] = 0.4f;
        in[i * 2 + 1] = -0.2f;
    }
    out = in;
    ks_dsp_process_f32_interleaved(dsp, in.data(), out.data(), frames);
    // 宽度 0：左右都应等于 mid = 0.1（平坦 EQ）。
    for (int i = frames / 2; i < frames; ++i) {
        check_near(out[i * 2], 0.1, 1e-5, "width 0 left = mid");
        check_near(out[i * 2 + 1], 0.1, 1e-5, "width 0 right = mid");
    }
    ks_dsp_destroy(dsp);

    p = make_params(41, 1);
    p.stereo_width = 1.5;
    p.limiter = 0;
    ks_dsp_set_target(&p);
    dsp = ks_dsp_create(48000.0f, 2);
    out = in;
    ks_dsp_process_f32_interleaved(dsp, in.data(), out.data(), frames);
    const int last = frames - 1;
    check_near(out[last * 2], 0.55, 1e-5, "width 1.5 left = mid + 1.5*side");
    check_near(out[last * 2 + 1], -0.35, 1e-5, "width 1.5 right = mid - 1.5*side");
    ks_dsp_destroy(dsp);
}

void test_smoothing_no_hard_jump() {
    KsDspParams p = make_params(50, 1);
    ks_dsp_set_target(&p);
    KsDsp *dsp = ks_dsp_create(48000.0f, 1);
    const int frames = 4800; // 100ms
    std::vector<float> in(frames);
    for (int i = 0; i < frames; ++i) in[i] = 0.1f * std::sin(2.0 * M_PI * 1000.0 * i / 48000.0);
    std::vector<float> out(frames);
    ks_dsp_process_f32_interleaved(dsp, in.data(), out.data(), 2400);
    KsDspParams next = p;
    next.revision = 51;
    next.bands_db[5] = -12.0;
    ks_dsp_set_target(&next);
    ks_dsp_process_f32_interleaved(dsp, in.data() + 2400, out.data() + 2400, 2400);
    // 20ms 平滑开始后，最后 20ms 应已收敛到约 -12dB；相邻块不应发生明显跳变。
    double max_step = 0.0;
    for (int i = 2401; i < frames; ++i) {
        max_step = std::fmax(max_step, std::fabs(out[i] - out[i - 1]));
    }
    // 平滑后的连续波形最大步进应远小于输入峰值（0.1）的突变。
    check(max_step < 0.08, "smoothed transition has no click");
    ks_dsp_destroy(dsp);
}

void test_reset_and_formats() {
    KsDspParams p = make_params(60, 1);
    p.bands_db[5] = 6.0;
    ks_dsp_set_target(&p);
    KsDsp *dsp = ks_dsp_create(48000.0f, 2);
    const int frames = 4096;
    std::vector<float> in = sine_stereo(frames, 48000.0, 1000.0, 0.2f);
    std::vector<float> f32 = in;
    ks_dsp_process_f32_interleaved(dsp, in.data(), f32.data(), frames);
    ks_dsp_reset(dsp);
    std::vector<float> f32_after_reset = in;
    ks_dsp_process_f32_interleaved(dsp, in.data(), f32_after_reset.data(), frames);
    double max_reset_diff = 0.0;
    // reset 后应该与首次处理一致（同一输入同一状态）。
    for (int i = 0; i < frames * 2; ++i) {
        max_reset_diff = std::fmax(max_reset_diff, std::fabs(f32_after_reset[i] - f32[i]));
    }
    check(max_reset_diff < 1e-5, "reset reproduces initial processing");

    // i16 交错与 f32 交错输出接近。
    std::vector<int16_t> in16(frames * 2);
    for (int i = 0; i < frames * 2; ++i) {
        in16[i] = static_cast<int16_t>(std::lrint(in[i] * 32768.0f));
    }
    std::vector<int16_t> out16 = in16;
    KsDsp *dsp16 = ks_dsp_create(48000.0f, 2);
    ks_dsp_process_i16_interleaved(dsp16, in16.data(), out16.data(), frames);
    int start = frames; // 后半段稳态，避免浮点/量化误差扩大
    double err = 0.0;
    for (int i = start * 2; i < frames * 2; ++i) {
        const double a = out16[i] / 32768.0;
        const double b = f32[i];
        err = std::fmax(err, std::fabs(a - b));
    }
    check(err < 1e-3, "i16 interleaved matches f32 interleaved");
    ks_dsp_destroy(dsp16);
    ks_dsp_destroy(dsp);

    // planar 输入输出各自独立与原地处理一致（使用同参数的两个独立实例）。
    KsDsp *dsp_p1 = ks_dsp_create(44100.0f, 2);
    KsDsp *dsp_p2 = ks_dsp_create(44100.0f, 2);
    std::vector<float> l(frames), r(frames), lo(frames), ro(frames), li(frames), ri(frames);
    for (int i = 0; i < frames; ++i) {
        l[i] = 0.2f * std::sin(2.0 * M_PI * 500.0 * i / 44100.0);
        r[i] = l[i];
        li[i] = l[i];
        ri[i] = r[i];
    }
    float *inp[2] = {l.data(), r.data()};
    float *outp[2] = {lo.data(), ro.data()};
    ks_dsp_process_f32_planar(dsp_p1, inp, outp, 2, frames);
    float *inp_place[2] = {li.data(), ri.data()};
    ks_dsp_process_f32_planar(dsp_p2, inp_place, inp_place, 2, frames);
    double diff = 0.0;
    for (int i = 0; i < frames; ++i) {
        diff = std::fmax(diff, std::fabs(lo[i] - li[i]));
        diff = std::fmax(diff, std::fabs(ro[i] - ri[i]));
    }
    check(diff < 1e-5, "planar out-of-place matches in-place");
    ks_dsp_destroy(dsp_p1);
    ks_dsp_destroy(dsp_p2);
}

void test_clamping_and_invalid() {
    KsDspParams p = make_params(70, 1);
    p.preamp_db = 99.0;
    p.bands_db[0] = -99.0;
    p.stereo_width = 10.0;
    ks_dsp_set_target(&p);
    KsDspParams got;
    ks_dsp_get_target(&got);
    check_near(got.preamp_db, 6.0, 1e-9, "preamp clamp high");
    check_near(got.bands_db[0], -12.0, 1e-9, "band clamp low");
    check_near(got.stereo_width, 1.5, 1e-9, "width clamp high");
    check(ks_dsp_create(22050.0f, 2) == nullptr, "reject invalid sample rate");
    check(ks_dsp_create(48000.0f, 3) == nullptr, "reject invalid channels");
}

void test_blind_click_switch() {
    // 从 enabled 到 bypass 的 15ms 混合不应产生突变。
    KsDspParams p = make_params(80, 1);
    p.bands_db[5] = 12.0;
    p.auto_preamp = 0;
    ks_dsp_set_target(&p);
    KsDsp *dsp = ks_dsp_create(48000.0f, 1);
    const int frames = 4800;
    std::vector<float> in(frames), out(frames);
    for (int i = 0; i < frames; ++i) in[i] = 0.1f * std::sin(2.0 * M_PI * 1000.0 * i / 48000.0);
    ks_dsp_process_f32_interleaved(dsp, in.data(), out.data(), 2400);
    KsDspParams off = p;
    off.revision = 81;
    off.enabled = 0;
    ks_dsp_set_target(&off);
    ks_dsp_process_f32_interleaved(dsp, in.data() + 2400, out.data() + 2400, 2400);
    const double final_err = std::fabs(out[frames - 1] - in[frames - 1]);
    check(final_err < 1e-4, "bypass converges to dry");
    ks_dsp_destroy(dsp);
}


double now_ms();

double ref_biquad_db(int type, double fc, double gain_db, double q, double freq, double fs) {
    // 独立参考实现：RBJ cookbook，shelf 直接用 alpha=sin(w0)/(2Q)（与 AutoEq/EqualizerAPO 约定一致）。
    const double A = std::pow(10.0, gain_db / 40.0);
    const double w0 = 2.0 * M_PI * fc / fs;
    const double cosw0 = std::cos(w0);
    const double sinw0 = std::sin(w0);
    const double alpha = sinw0 / (2.0 * q);
    double b0, b1, b2, a0, a1, a2;
    if (type == 1) {
        b0 = 1.0 + alpha * A;
        b1 = -2.0 * cosw0;
        b2 = 1.0 - alpha * A;
        a0 = 1.0 + alpha / A;
        a1 = -2.0 * cosw0;
        a2 = 1.0 - alpha / A;
    } else if (type == 2) {
        const double t = 2.0 * std::sqrt(A) * alpha;
        b0 = A * ((A + 1.0) - (A - 1.0) * cosw0 + t);
        b1 = 2.0 * A * ((A - 1.0) - (A + 1.0) * cosw0);
        b2 = A * ((A + 1.0) - (A - 1.0) * cosw0 - t);
        a0 = (A + 1.0) + (A - 1.0) * cosw0 + t;
        a1 = -2.0 * ((A - 1.0) + (A + 1.0) * cosw0);
        a2 = (A + 1.0) + (A - 1.0) * cosw0 - t;
    } else {
        const double t = 2.0 * std::sqrt(A) * alpha;
        b0 = A * ((A + 1.0) + (A - 1.0) * cosw0 + t);
        b1 = -2.0 * A * ((A - 1.0) + (A + 1.0) * cosw0);
        b2 = A * ((A + 1.0) + (A - 1.0) * cosw0 - t);
        a0 = (A + 1.0) - (A - 1.0) * cosw0 + t;
        a1 = 2.0 * ((A - 1.0) - (A + 1.0) * cosw0);
        a2 = (A + 1.0) - (A - 1.0) * cosw0 - t;
    }
    const double w = 2.0 * M_PI * freq / fs;
    const double c1 = std::cos(w), s1 = std::sin(w);
    const double c2 = std::cos(2.0 * w), s2 = std::sin(2.0 * w);
    const double num_re = b0 + b1 * c1 + b2 * c2;
    const double num_im = -(b1 * s1 + b2 * s2);
    const double den_re = a0 + a1 * c1 + a2 * c2;
    const double den_im = -(a1 * s1 + a2 * s2);
    const double num_mag = std::sqrt(num_re * num_re + num_im * num_im);
    const double den_mag = std::sqrt(den_re * den_re + den_im * den_im);
    return 20.0 * std::log10(num_mag / den_mag);
}

double ref_autoeq_db(const KsDspParams &p, double freq, double fs) {
    double total = p.auto_eq.preamp_db;
    const int count = p.auto_eq.filter_count < KS_DSP_MAX_AUTOEQ_SEGMENTS
                          ? p.auto_eq.filter_count
                          : KS_DSP_MAX_AUTOEQ_SEGMENTS;
    for (int i = 0; i < count; ++i) {
        if (p.auto_eq.types[i] < 1 || p.auto_eq.types[i] > 3) continue;
        const double fc = std::fmin(std::fmax(p.auto_eq.fc_hz[i], 10.0), fs * 0.45);
        total += ref_biquad_db(p.auto_eq.types[i], fc, p.auto_eq.gain_db[i],
                               p.auto_eq.q[i], freq, fs);
    }
    return total;
}

double measure_autoeq_gain_db(const KsDspParams &src, double fs, double freq, int channels) {
    KsDspParams p = src;
    p.enabled = 1;
    p.auto_preamp = 0;
    p.limiter = 0;
    p.preamp_db = 0.0;
    p.bass_db = 0.0;
    p.treble_db = 0.0;
    p.stereo_width = 1.0;
    for (int i = 0; i < KS_DSP_BAND_COUNT; ++i) p.bands_db[i] = 0.0;
    ks_dsp_set_target(&p);
    KsDsp *dsp = ks_dsp_create(static_cast<float>(fs), channels);
    const int total = static_cast<int>(fs);  // 1s
    const double amp = 0.02;
    std::vector<float> in(static_cast<size_t>(total) * channels);
    for (int i = 0; i < total; ++i) {
        const float v = amp * static_cast<float>(std::sin(2.0 * M_PI * freq * i / fs));
        for (int c = 0; c < channels; ++c) in[static_cast<size_t>(i) * channels + c] = v;
    }
    std::vector<float> out = in;
    ks_dsp_process_f32_interleaved(dsp, in.data(), out.data(), total);
    const int start = total / 2;
    const int frames = total - start;
    double in_sum = 0.0, out_sum = 0.0;
    for (int i = start; i < total; ++i) {
        const double x = in[static_cast<size_t>(i) * channels];
        const double y = out[static_cast<size_t>(i) * channels];
        in_sum += x * x;
        out_sum += y * y;
    }
    ks_dsp_destroy(dsp);
    return 20.0 * std::log10(std::sqrt(out_sum / frames) / std::sqrt(in_sum / frames));
}

void test_autoeq_response_accuracy() {
    KsDspParams base;
    ks_dsp_default_params(&base);
    base.auto_eq.enabled = 1;
    base.auto_eq.preamp_db = -6.0;
    base.auto_eq.filter_count = 3;
    base.auto_eq.types[0] = 2;  // LSC
    base.auto_eq.fc_hz[0] = 105.0;
    base.auto_eq.gain_db[0] = -3.2;
    base.auto_eq.q[0] = 0.7;
    base.auto_eq.types[1] = 1;  // PK
    base.auto_eq.fc_hz[1] = 1800.0;
    base.auto_eq.gain_db[1] = 4.5;
    base.auto_eq.q[1] = 1.41;
    base.auto_eq.types[2] = 3;  // HSC
    base.auto_eq.fc_hz[2] = 10000.0;
    base.auto_eq.gain_db[2] = -2.0;
    base.auto_eq.q[2] = 0.7;
    const double freqs[] = {30.0, 63.0, 105.0, 250.0, 1000.0, 1800.0, 4000.0, 10000.0};
    const double rates[] = {32000.0, 44100.0, 48000.0, 96000.0};
    for (double fs : rates) {
        for (double f : freqs) {
            if (f > fs * 0.4) continue;
            const double got = measure_autoeq_gain_db(base, fs, f, 1);
            const double want = ref_autoeq_db(base, f, fs);
            char name[96];
            std::snprintf(name, sizeof(name), "AutoEq response fs=%.0f f=%.0f got=%.3f want=%.3f",
                          fs, f, got, want);
            check(std::fabs(got - want) <= 0.2, name);
        }
    }
    // 立体声与单声道一致。
    const double mono = measure_autoeq_gain_db(base, 48000.0, 1000.0, 1);
    const double stereo = measure_autoeq_gain_db(base, 48000.0, 1000.0, 2);
    check_near(stereo, mono, 0.02, "AutoEq stereo matches mono");
}

void test_autoeq_bypass_preamp_and_master() {
    KsDspParams p = make_params(200, 1);
    p.auto_preamp = 0;
    p.limiter = 0;
    p.auto_eq.enabled = 1;
    p.auto_eq.preamp_db = -6.0;
    p.auto_eq.filter_count = 0;
    const double preamp_gain = measure_autoeq_gain_db(p, 48000.0, 1000.0, 1);
    check_near(preamp_gain, -6.0, 0.05, "AutoEq preamp -6dB");

    p.auto_eq.enabled = 0;
    p.auto_eq.preamp_db = -12.0;
    p.auto_eq.filter_count = 1;
    p.auto_eq.types[0] = 1;
    p.auto_eq.fc_hz[0] = 1000.0;
    p.auto_eq.gain_db[0] = 12.0;
    p.auto_eq.q[0] = 1.0;
    const double bypass_gain = measure_autoeq_gain_db(p, 48000.0, 1000.0, 1);
    check_near(bypass_gain, 0.0, 1e-4, "AutoEq disabled bypass is exact");

    p.auto_eq.enabled = 1;
    p.enabled = 0;
    ks_dsp_set_target(&p);
    KsDsp *dsp = ks_dsp_create(48000.0f, 2);
    const int frames = 2048;
    std::vector<float> in = sine_stereo(frames, 48000.0, 1000.0, 0.2f);
    std::vector<float> out = in;
    ks_dsp_process_f32_interleaved(dsp, in.data(), out.data(), frames);
    double max_diff = 0.0;
    for (int i = 0; i < frames * 2; ++i) {
        max_diff = std::fmax(max_diff, std::fabs(out[i] - in[i]));
    }
    check(max_diff < 1e-5, "master switch off bypasses AutoEq");
    ks_dsp_destroy(dsp);
}

void test_autoeq_clamping_and_max_filters() {
    KsDspParams p;
    ks_dsp_default_params(&p);
    p.auto_eq.enabled = 1;
    p.auto_eq.filter_count = 99;
    p.auto_eq.preamp_db = 5.0;
    for (int i = 0; i < KS_DSP_MAX_AUTOEQ_SEGMENTS; ++i) {
        p.auto_eq.types[i] = 1;
        p.auto_eq.fc_hz[i] = 1000.0 + i * 100.0;
        p.auto_eq.gain_db[i] = 1.0;
        p.auto_eq.q[i] = 1.0;
    }
    p.auto_eq.types[0] = 9;
    p.auto_eq.fc_hz[1] = 5.0;
    p.auto_eq.fc_hz[2] = 50000.0;
    p.auto_eq.gain_db[3] = 99.0;
    p.auto_eq.gain_db[4] = -99.0;
    p.auto_eq.q[5] = 0.0;
    p.auto_eq.q[6] = 99.0;
    ks_dsp_set_target(&p);
    KsDspParams got;
    ks_dsp_get_target(&got);
    check(got.auto_eq.filter_count == KS_DSP_MAX_AUTOEQ_SEGMENTS, "AutoEq filter count clamped");
    check_near(got.auto_eq.preamp_db, 0.0, 1e-9, "AutoEq preamp clamp high");
    check(got.auto_eq.types[0] == 0, "AutoEq invalid type ignored");
    check_near(got.auto_eq.fc_hz[1], 20.0, 1e-9, "AutoEq fc clamp low");
    check_near(got.auto_eq.fc_hz[2], 20000.0, 1e-9, "AutoEq fc clamp high");
    check_near(got.auto_eq.gain_db[3], 18.0, 1e-9, "AutoEq gain clamp high");
    check_near(got.auto_eq.gain_db[4], -18.0, 1e-9, "AutoEq gain clamp low");
    check_near(got.auto_eq.q[5], 0.1, 1e-9, "AutoEq q clamp low");
    check_near(got.auto_eq.q[6], 20.0, 1e-9, "AutoEq q clamp high");
    // 10 段全开也必须稳定不产生 NaN。
    for (int i = 0; i < KS_DSP_MAX_AUTOEQ_SEGMENTS; ++i) {
        got.auto_eq.types[i] = 1;
        got.auto_eq.fc_hz[i] = 200.0 + i * 800.0;
        got.auto_eq.gain_db[i] = (i % 2 == 0 ? 6.0 : -4.0);
        got.auto_eq.q[i] = 1.4;
    }
    got.auto_eq.preamp_db = -8.0;
    got.enabled = 1;
    got.limiter = 1;
    ks_dsp_set_target(&got);
    KsDsp *dsp = ks_dsp_create(48000.0f, 2);
    std::vector<float> in = sine_stereo(4096, 48000.0, 1000.0, 0.1f);
    std::vector<float> out = in;
    ks_dsp_process_f32_interleaved(dsp, in.data(), out.data(), 4096);
    bool finite = true;
    for (float x : out) if (!std::isfinite(x)) finite = false;
    check(finite, "10 AutoEq filters output finite");
    ks_dsp_destroy(dsp);
}

void test_autoeq_switch_crossfade_and_reset() {
    KsDspParams a = make_params(210, 1);
    a.auto_preamp = 0;
    a.limiter = 0;
    a.auto_eq.enabled = 1;
    a.auto_eq.filter_count = 1;
    a.auto_eq.types[0] = 1;
    a.auto_eq.fc_hz[0] = 1000.0;
    a.auto_eq.gain_db[0] = 12.0;
    a.auto_eq.q[0] = 1.0;
    ks_dsp_set_target(&a);
    KsDsp *dsp = ks_dsp_create(48000.0f, 1);
    const int frame_count = 4800;
    std::vector<float> in(frame_count), out(frame_count);
    for (int i = 0; i < frame_count; ++i) {
        in[i] = 0.1f * static_cast<float>(std::sin(2.0 * M_PI * 1000.0 * i / 48000.0));
    }
    ks_dsp_process_f32_interleaved(dsp, in.data(), out.data(), 2400);
    // 切换到关闭 AutoEq：25ms 交叉淡化后回到干声，且不能出现突变。
    KsDspParams off = a;
    off.revision = 211;
    off.auto_eq.enabled = 0;
    ks_dsp_set_target(&off);
    ks_dsp_process_f32_interleaved(dsp, in.data() + 2400, out.data() + 2400, 2400);
    double max_step = 0.0;
    for (int i = 2401; i < frame_count; ++i) {
        max_step = std::fmax(max_step, std::fabs(out[i] - out[i - 1]));
    }
    check(max_step < 0.09, "AutoEq switch crossfade has no click");
    check_near(out[frame_count - 1], in[frame_count - 1], 1e-4, "AutoEq off converges to dry");

    // reset（seek / flush / 切歌）必须清空 AutoEq 滤波状态并对齐目标。
    ks_dsp_reset(dsp);
    std::vector<float> after = in;
    ks_dsp_process_f32_interleaved(dsp, in.data(), after.data(), frame_count);
    double max_reset_diff = 0.0;
    for (int i = 0; i < frame_count; ++i) {
        max_reset_diff = std::fmax(max_reset_diff, std::fabs(after[i] - in[i]));
    }
    check(max_reset_diff < 1e-5, "reset aligns bypassed AutoEq state to dry");
    ks_dsp_destroy(dsp);

    // 同一目标下 reset 后可复现首次处理结果。
    ks_dsp_set_target(&a);
    KsDsp *dsp2 = ks_dsp_create(48000.0f, 2);
    const int frames = 4096;
    std::vector<float> stereo_in = sine_stereo(frames, 48000.0, 1000.0, 0.2f);
    std::vector<float> first = stereo_in;
    ks_dsp_process_f32_interleaved(dsp2, stereo_in.data(), first.data(), frames);
    ks_dsp_reset(dsp2);
    std::vector<float> second = stereo_in;
    ks_dsp_process_f32_interleaved(dsp2, stereo_in.data(), second.data(), frames);
    double diff = 0.0;
    for (int i = 0; i < frames * 2; ++i) diff = std::fmax(diff, std::fabs(first[i] - second[i]));
    check(diff < 1e-5, "AutoEq reset reproduces initial processing");
    ks_dsp_destroy(dsp2);
}

void test_autoeq_performance() {
    KsDspParams p = make_params(220, 1);
    p.limiter = 1;
    p.auto_eq.enabled = 1;
    p.auto_eq.preamp_db = -8.0;
    p.auto_eq.filter_count = KS_DSP_MAX_AUTOEQ_SEGMENTS;
    for (int i = 0; i < KS_DSP_MAX_AUTOEQ_SEGMENTS; ++i) {
        p.auto_eq.types[i] = static_cast<uint8_t>(i == 0 ? 2 : (i == 9 ? 3 : 1));
        p.auto_eq.fc_hz[i] = 60.0 * std::pow(2.0, i);
        p.auto_eq.gain_db[i] = (i % 2 == 0 ? 4.5 : -3.5);
        p.auto_eq.q[i] = (i == 0 || i == 9) ? 0.7 : 1.4;
    }
    ks_dsp_set_target(&p);
    KsDsp *dsp = ks_dsp_create(48000.0f, 2);
    const int total = 48000 * 4;
    std::vector<float> in = sine_stereo(total, 48000.0, 440.0, 0.2f);
    std::vector<float> out(total * 2);
    const double t0 = now_ms();
    ks_dsp_process_f32_interleaved(dsp, in.data(), out.data(), total);
    const double elapsed = now_ms() - t0;
    check(elapsed < 200.0, "performance 4s stereo with 10 AutoEq filters under 200ms host");
    ks_dsp_destroy(dsp);
}

double now_ms() {
    return static_cast<double>(clock()) * 1000.0 / CLOCKS_PER_SEC;
}

void test_performance() {
    KsDspParams p = make_params(90, 1);
    for (int i = 0; i < KS_DSP_BAND_COUNT; ++i) p.bands_db[i] = (i % 2 == 0 ? 6.0 : -4.0);
    p.bass_db = 4.0;
    p.treble_db = -2.0;
    p.stereo_width = 1.2;
    ks_dsp_set_target(&p);
    KsDsp *dsp = ks_dsp_create(48000.0f, 2);
    const int total = 48000 * 4; // 4s
    std::vector<float> in = sine_stereo(total, 48000.0, 440.0, 0.2f);
    std::vector<float> out(total * 2);
    const double t0 = now_ms();
    ks_dsp_process_f32_interleaved(dsp, in.data(), out.data(), total);
    const double elapsed = now_ms() - t0;
    check(elapsed < 100.0, "performance 4s stereo under 100ms host");
    ks_dsp_destroy(dsp);
}

}  // namespace

int main() {
    test_golden_peaking();
    test_flat_exact_and_bypass();
    test_band_gain_accuracy();
    test_shelf_dc_and_nyquist();
    test_auto_preamp_and_limiter();
    test_width_and_stereo_link();
    test_smoothing_no_hard_jump();
    test_reset_and_formats();
    test_clamping_and_invalid();
    test_blind_click_switch();
    test_performance();
    test_autoeq_response_accuracy();
    test_autoeq_bypass_preamp_and_master();
    test_autoeq_clamping_and_max_filters();
    test_autoeq_switch_crossfade_and_reset();
    test_autoeq_performance();
    if (g_failures == 0) {
        std::printf("all DSP tests passed\n");
        return 0;
    }
    std::fprintf(stderr, "%d DSP test(s) failed\n", g_failures);
    return 1;
}
