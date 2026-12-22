// JNI 桥：把 Kotlin 的 KesongPluginNative 调用转给 kesong_qjs.c。
// 所有字符串都以 UTF-8 字节数组传递，避免 NewStringUTF 对 4 字节字符的 modified UTF-8 问题。
#include <jni.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#include "kesong_qjs.h"

JNIEXPORT jlong JNICALL
Java_com_yd_kesong_music_KesongPluginNative_create(JNIEnv *env, jobject thiz,
                                                    jlong memory_limit,
                                                    jlong stack_limit) {
  (void)env;
  (void)thiz;
  KeSongQjs *rt = kesong_qjs_create((size_t)memory_limit, (size_t)stack_limit);
  return (jlong)(intptr_t)rt;
}

JNIEXPORT void JNICALL
Java_com_yd_kesong_music_KesongPluginNative_destroy(JNIEnv *env, jobject thiz,
                                                     jlong handle) {
  (void)env;
  (void)thiz;
  kesong_qjs_destroy((KeSongQjs *)(intptr_t)handle);
}

static char *copy_jbytes(JNIEnv *env, jbyteArray arr) {
  if (!arr) return NULL;
  jsize len = (*env)->GetArrayLength(env, arr);
  char *buf = (char *)malloc((size_t)len + 1);
  if (!buf) return NULL;
  if (len > 0) {
    (*env)->GetByteArrayRegion(env, arr, 0, len, (jbyte *)buf);
  }
  buf[len] = 0;
  return buf;
}

static jbyteArray take_jbytes(JNIEnv *env, char *s) {
  if (!s) return NULL;
  size_t len = strlen(s);
  jbyteArray out = (*env)->NewByteArray(env, (jsize)len);
  if (out) {
    (*env)->SetByteArrayRegion(env, out, 0, (jsize)len, (const jbyte *)s);
  }
  kesong_qjs_free(s);
  return out;
}

JNIEXPORT jbyteArray JNICALL
Java_com_yd_kesong_music_KesongPluginNative_eval(JNIEnv *env, jobject thiz,
                                                  jlong handle,
                                                  jbyteArray code,
                                                  jbyteArray filename) {
  (void)thiz;
  char *c_code = copy_jbytes(env, code);
  char *c_name = copy_jbytes(env, filename);
  char *result = kesong_qjs_eval((KeSongQjs *)(intptr_t)handle, c_code,
                                 c_name ? c_name : "<eval>");
  free(c_code);
  free(c_name);
  return take_jbytes(env, result);
}

JNIEXPORT jbyteArray JNICALL
Java_com_yd_kesong_music_KesongPluginNative_pump(JNIEnv *env, jobject thiz,
                                                  jlong handle) {
  (void)thiz;
  return take_jbytes(env,
                     kesong_qjs_pump((KeSongQjs *)(intptr_t)handle));
}

JNIEXPORT jbyteArray JNICALL
Java_com_yd_kesong_music_KesongPluginNative_takeRequests(JNIEnv *env,
                                                          jobject thiz,
                                                          jlong handle) {
  (void)thiz;
  return take_jbytes(
      env, kesong_qjs_take_requests((KeSongQjs *)(intptr_t)handle));
}

JNIEXPORT void JNICALL
Java_com_yd_kesong_music_KesongPluginNative_resolve(JNIEnv *env, jobject thiz,
                                                     jlong handle, jint id,
                                                     jboolean ok,
                                                     jbyteArray payload) {
  (void)thiz;
  char *c_payload = copy_jbytes(env, payload);
  kesong_qjs_resolve((KeSongQjs *)(intptr_t)handle, (int)id, ok ? 1 : 0,
                     c_payload);
  free(c_payload);
}

JNIEXPORT void JNICALL
Java_com_yd_kesong_music_KesongPluginNative_interrupt(JNIEnv *env,
                                                       jobject thiz,
                                                       jlong handle) {
  (void)env;
  (void)thiz;
  kesong_qjs_interrupt((KeSongQjs *)(intptr_t)handle);
}