LOCAL_PATH := $(call my-dir)

include $(CLEAR_VARS)

LOCAL_MODULE := libhttps
LOCAL_MODULE_FILENAME := libhttps

LOCAL_CFLAGS := -O2 -DNOMINMAX
LOCAL_CPPFLAGS := -std=c++11
LOCAL_ARM_NEON := true

LOCAL_C_INCLUDES := \
	$(LOCAL_PATH)/src \
	$(LOCAL_PATH)/src/android

LOCAL_SRC_FILES := \
	src/lua/main.cpp \
	src/common/HTTPS.cpp \
	src/common/HTTPRequest.cpp \
	src/common/HTTPSClient.cpp \
	src/common/PlaintextConnection.cpp \
	src/android/AndroidClient.cpp \
	src/generic/UnixLibraryLoader.cpp

LOCAL_SHARED_LIBRARIES := liblove

include $(BUILD_SHARED_LIBRARY)
