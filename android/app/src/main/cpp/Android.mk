LOCAL_PATH := $(call my-dir)

include $(CLEAR_VARS)

LOCAL_MODULE := kesong_qjs
LOCAL_SRC_FILES := \
    quickjs/quickjs.c \
    quickjs/libregexp.c \
    quickjs/libunicode.c \
    quickjs/dtoa.c \
    kesong_qjs.c \
    jni/kesong_plugin_jni.c
LOCAL_C_INCLUDES := $(LOCAL_PATH) $(LOCAL_PATH)/quickjs
LOCAL_CFLAGS := -O2 -D_GNU_SOURCE -DCONFIG_VERSION=\"0.18.0\" -funsigned-char \
    -Wno-unused-parameter -Wno-sign-compare -Wno-format -Wno-unused-result \
    -Wno-unused-but-set-variable -Wno-missing-field-initializers \
    -Wno-array-bounds -Wno-stringop-truncation
LOCAL_LDLIBS := -lm -llog

include $(BUILD_SHARED_LIBRARY)