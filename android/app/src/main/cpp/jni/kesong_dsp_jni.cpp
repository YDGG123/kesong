#include <jni.h>

#include <cstdint>
#include <cstring>

#include "kesong_dsp.h"

namespace {

KsDsp *handle_to_dsp(jlong handle) {
    return reinterpret_cast<KsDsp *>(static_cast<intptr_t>(handle));
}

}  // namespace

extern "C" {

JNIEXPORT jlong JNICALL
Java_com_yd_kesong_music_KsDspNative_nativeCreate(JNIEnv *, jobject, jfloat sampleRate, jint channels) {
    KsDsp *dsp = ks_dsp_create(static_cast<float>(sampleRate), static_cast<int>(channels));
    return static_cast<jlong>(reinterpret_cast<intptr_t>(dsp));
}

JNIEXPORT void JNICALL
Java_com_yd_kesong_music_KsDspNative_nativeDestroy(JNIEnv *, jobject, jlong handle) {
    ks_dsp_destroy(handle_to_dsp(handle));
}

JNIEXPORT void JNICALL
Java_com_yd_kesong_music_KsDspNative_nativeReset(JNIEnv *, jobject, jlong handle) {
    ks_dsp_reset(handle_to_dsp(handle));
}

JNIEXPORT jint JNICALL
Java_com_yd_kesong_music_KsDspNative_nativeSetTarget(
    JNIEnv *env, jobject, jint revision, jboolean enabled, jboolean auto_preamp, jboolean limiter,
    jdouble preamp_db, jdoubleArray bands, jdouble bass_db, jdouble treble_db, jdouble stereo_width,
    jboolean auto_eq_enabled, jdouble auto_eq_preamp_db, jintArray auto_eq_types,
    jdoubleArray auto_eq_fc_hz, jdoubleArray auto_eq_gain_db, jdoubleArray auto_eq_q) {
    KsDspParams params;
    ks_dsp_default_params(&params);
    params.revision = static_cast<uint32_t>(revision);
    params.enabled = enabled ? 1 : 0;
    params.auto_preamp = auto_preamp ? 1 : 0;
    params.limiter = limiter ? 1 : 0;
    params.preamp_db = static_cast<double>(preamp_db);
    params.bass_db = static_cast<double>(bass_db);
    params.treble_db = static_cast<double>(treble_db);
    params.stereo_width = static_cast<double>(stereo_width);
    if (bands != nullptr && env->GetArrayLength(bands) >= KS_DSP_BAND_COUNT) {
        env->GetDoubleArrayRegion(bands, 0, KS_DSP_BAND_COUNT, params.bands_db);
    }
    params.auto_eq.enabled = auto_eq_enabled ? 1 : 0;
    params.auto_eq.preamp_db = static_cast<double>(auto_eq_preamp_db);
    params.auto_eq.filter_count = 0;
    if (auto_eq_types != nullptr) {
        const jsize n = env->GetArrayLength(auto_eq_types);
        const int count = n < KS_DSP_MAX_AUTOEQ_SEGMENTS ? static_cast<int>(n)
                                                         : KS_DSP_MAX_AUTOEQ_SEGMENTS;
        jint types[KS_DSP_MAX_AUTOEQ_SEGMENTS] = {0};
        env->GetIntArrayRegion(auto_eq_types, 0, count, types);
        for (int i = 0; i < count; ++i) {
            const jint t = types[i];
            params.auto_eq.types[i] = (t >= 1 && t <= 3) ? static_cast<uint8_t>(t) : 0;
        }
        params.auto_eq.filter_count = static_cast<uint8_t>(count);
    }
    if (auto_eq_fc_hz != nullptr && env->GetArrayLength(auto_eq_fc_hz) > 0) {
        const jsize n = env->GetArrayLength(auto_eq_fc_hz);
        const int count = n < KS_DSP_MAX_AUTOEQ_SEGMENTS ? static_cast<int>(n)
                                                         : KS_DSP_MAX_AUTOEQ_SEGMENTS;
        env->GetDoubleArrayRegion(auto_eq_fc_hz, 0, count, params.auto_eq.fc_hz);
    }
    if (auto_eq_gain_db != nullptr && env->GetArrayLength(auto_eq_gain_db) > 0) {
        const jsize n = env->GetArrayLength(auto_eq_gain_db);
        const int count = n < KS_DSP_MAX_AUTOEQ_SEGMENTS ? static_cast<int>(n)
                                                         : KS_DSP_MAX_AUTOEQ_SEGMENTS;
        env->GetDoubleArrayRegion(auto_eq_gain_db, 0, count, params.auto_eq.gain_db);
    }
    if (auto_eq_q != nullptr && env->GetArrayLength(auto_eq_q) > 0) {
        const jsize n = env->GetArrayLength(auto_eq_q);
        const int count = n < KS_DSP_MAX_AUTOEQ_SEGMENTS ? static_cast<int>(n)
                                                         : KS_DSP_MAX_AUTOEQ_SEGMENTS;
        env->GetDoubleArrayRegion(auto_eq_q, 0, count, params.auto_eq.q);
    }
    if (env->ExceptionCheck()) {
        env->ExceptionClear();
        return revision;
    }
    ks_dsp_set_target(&params);
    return revision;
}

JNIEXPORT jboolean JNICALL
Java_com_yd_kesong_music_KsDspNative_nativeProcessI16Direct(
    JNIEnv *env, jobject, jlong handle, jobject input, jint input_offset_bytes, jobject output,
    jint frames) {
    KsDsp *dsp = handle_to_dsp(handle);
    if (dsp == nullptr || input == nullptr || output == nullptr || frames <= 0) {
        return JNI_FALSE;
    }
    auto *in_base = static_cast<uint8_t *>(env->GetDirectBufferAddress(input));
    auto *out_base = static_cast<uint8_t *>(env->GetDirectBufferAddress(output));
    if (in_base == nullptr || out_base == nullptr || input_offset_bytes < 0) {
        return JNI_FALSE;
    }
    const jlong in_cap = env->GetDirectBufferCapacity(input);
    const jlong out_cap = env->GetDirectBufferCapacity(output);
    const jlong bytes = static_cast<jlong>(frames) * 2 * 2;
    if (in_cap < static_cast<jlong>(input_offset_bytes) + bytes || out_cap < bytes) {
        return JNI_FALSE;
    }
    ks_dsp_process_i16_interleaved(
        dsp,
        reinterpret_cast<const int16_t *>(in_base + input_offset_bytes),
        reinterpret_cast<int16_t *>(out_base),
        static_cast<int>(frames));
    return JNI_TRUE;
}

JNIEXPORT jboolean JNICALL
Java_com_yd_kesong_music_KsDspNative_nativeProcessI16Array(
    JNIEnv *env, jobject, jlong handle, jbyteArray input, jint input_offset_bytes,
    jbyteArray output, jint frames) {
    KsDsp *dsp = handle_to_dsp(handle);
    if (dsp == nullptr || input == nullptr || output == nullptr || frames <= 0 ||
        input_offset_bytes < 0) {
        return JNI_FALSE;
    }
    const jsize in_len = env->GetArrayLength(input);
    const jsize out_len = env->GetArrayLength(output);
    const jint bytes = frames * 2 * 2;
    if (in_len < input_offset_bytes + bytes || out_len < bytes) return JNI_FALSE;
    jbyte *in_ptr = env->GetByteArrayElements(input, nullptr);
    jbyte *out_ptr = env->GetByteArrayElements(output, nullptr);
    if (in_ptr == nullptr || out_ptr == nullptr) {
        if (in_ptr != nullptr) env->ReleaseByteArrayElements(input, in_ptr, JNI_ABORT);
        if (out_ptr != nullptr) env->ReleaseByteArrayElements(output, out_ptr, JNI_ABORT);
        return JNI_FALSE;
    }
    ks_dsp_process_i16_interleaved(
        dsp,
        reinterpret_cast<const int16_t *>(in_ptr + input_offset_bytes),
        reinterpret_cast<int16_t *>(out_ptr),
        static_cast<int>(frames));
    env->ReleaseByteArrayElements(input, in_ptr, JNI_ABORT);
    env->ReleaseByteArrayElements(output, out_ptr, 0);
    return JNI_TRUE;
}

}  // extern "C"
