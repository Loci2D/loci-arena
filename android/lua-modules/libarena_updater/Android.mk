LOCAL_PATH := $(call my-dir)

include $(CLEAR_VARS)

LOCAL_MODULE := libarena_updater
LOCAL_SRC_FILES := updater.c
LOCAL_C_INCLUDES := $(LOCAL_PATH)/../../LuaJIT-2.1/src $(LOCAL_PATH)/../../SDL2/include
LOCAL_SHARED_LIBRARIES := liblove

include $(BUILD_SHARED_LIBRARY)
