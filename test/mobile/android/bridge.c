#include "app.h"

#include <jni.h>

/// The calls of Java that lead to Dart, and those of Dart that lead to Java.
static JNIEnv *java;
static jclass main_class;

static int64_t host(int64_t n) {
  jmethodID method = (*java)->GetStaticMethodID(java, main_class, "host",
                                                "(J)J");
  return (*java)->CallStaticLongMethod(java, main_class, method, n);
}

JNIEXPORT jstring JNICALL Java_dev_dartc_app_Main_describe(JNIEnv *env,
                                                           jclass type) {
  uint8_t text[256];
  describe(text);
  return (*env)->NewStringUTF(env, (char *)text);
}

JNIEXPORT jlong JNICALL Java_dev_dartc_app_Main_triple(JNIEnv *env, jclass type,
                                                       jlong n) {
  return triple(n);
}

JNIEXPORT jlong JNICALL Java_dev_dartc_app_Main_relay(JNIEnv *env, jclass type,
                                                      jlong n) {
  java = env;
  main_class = type;
  return relay(host, n);
}
