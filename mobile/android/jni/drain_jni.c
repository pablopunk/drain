// Blood -> Java: the `Native` service of `main.blood`, carried out by `Platform`'s static methods on
// the caller's thread (BloodView's render thread, which is already attached to the VM).
#include "AndroidApp.h"
#include <android/log.h>
#include <jni.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/syscall.h>
#include <sys/utsname.h>
#include <time.h>
#include <unistd.h>

// Blood picks `struct stat`'s layout and `open`'s flags by asking `uname` for the CPU. On the
// x86 emulator the translated library is told x86_64, and every `stat` is then misread.
__attribute__((visibility("hidden"))) int uname(struct utsname *u) {
    if (syscall(__NR_uname, u)) return -1;
    strcpy(u->machine, "aarch64");
    return 0;
}

static JavaVM *vm;
static jclass platform;
static jmethodID m_request, m_poll, m_len, m_take, m_drop, m_call, m_flag, m_opened;

/// What `BloodView.postEvent` sends, as in `main.blood`'s `EV_POSTED`.
#define EV_POSTED 265

// A trap invalidates the app. Preserve its diagnostic in Android's crash record, as the view does.
static void check_trap(void) {
    if (!blood_last_trap_code()) return;
    const char *message = blood_last_trap_msg();
    __android_log_assert(NULL, "drain", "%s", message ? message : "Blood trap");
}

// `Sync`'s Blood, which no view holds.

static jlong headless_open(JNIEnv *env, jclass cls) {
    (void)env;
    (void)cls;
    uint64_t handle = blood_android_open(NULL, 0);
    check_trap();
    return (jlong)handle;
}

static void headless_event(JNIEnv *env, jclass cls, jlong handle, jint kind, jbyteArray text) {
    (void)cls;
    jsize len = (*env)->GetArrayLength(env, text);
    jbyte *data = len ? (*env)->GetByteArrayElements(env, text, NULL) : NULL;
    if (len && !data) return;
    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC, &now);
    blood_android_event((uint64_t)handle, EV_POSTED, 0, kind, 0,
                        (uint64_t)now.tv_sec * 1000000000u + (uint64_t)now.tv_nsec, false,
                        (const uint8_t *)data, (size_t)len);
    check_trap();
    if (data) (*env)->ReleaseByteArrayElements(env, text, data, JNI_ABORT);
}

static void headless_close(JNIEnv *env, jclass cls, jlong handle) {
    (void)env;
    (void)cls;
    (void)blood_android_close((uint64_t)handle);
    check_trap();
}

static void register_sync(JNIEnv *env) {
    jclass sync = (*env)->FindClass(env, "com/pablopunk/drain/Sync");
    if (!sync) return;
    const JNINativeMethod methods[] = {
        {"nativeOpen", "()J", (void *)headless_open},
        {"nativeEvent", "(JI[B)V", (void *)headless_event},
        {"nativeClose", "(J)V", (void *)headless_close},
    };
    (*env)->RegisterNatives(env, sync, methods, sizeof(methods) / sizeof(methods[0]));
}

// Sets `Platform.variables` in this library's C library. It is not Java's when the arm64 library
// runs translated on an x86 emulator, so `Os.setenv` alone would not reach Blood.
static void set_variables(JNIEnv *env) {
    jmethodID get = (*env)->GetStaticMethodID(env, platform, "variables", "()[Ljava/lang/String;");
    jobjectArray pairs = get ? (*env)->CallStaticObjectMethod(env, platform, get) : NULL;
    if (!pairs) return;
    for (jsize i = 0; i + 1 < (*env)->GetArrayLength(env, pairs); i += 2) {
        jstring name = (*env)->GetObjectArrayElement(env, pairs, i);
        jstring value = (*env)->GetObjectArrayElement(env, pairs, i + 1);
        const char *n = (*env)->GetStringUTFChars(env, name, NULL);
        const char *v = (*env)->GetStringUTFChars(env, value, NULL);
        setenv(n, v, 1);
        (*env)->ReleaseStringUTFChars(env, name, n);
        (*env)->ReleaseStringUTFChars(env, value, v);
    }
}

// Called from JNI_OnLoad, the one moment FindClass sees the app's class loader.
void drain_jni_init(uint64_t java_vm) {
    vm = (JavaVM *)(uintptr_t)java_vm;
    JNIEnv *env = NULL;
    if ((*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) != JNI_OK) return;
    jclass cls = (*env)->FindClass(env, "com/pablopunk/drain/Platform");
    if (!cls) return;
    platform = (*env)->NewGlobalRef(env, cls);
    m_request = (*env)->GetStaticMethodID(env, platform, "request", "([B[B)J");
    m_poll = (*env)->GetStaticMethodID(env, platform, "poll", "(J)I");
    m_len = (*env)->GetStaticMethodID(env, platform, "length", "(J)I");
    m_take = (*env)->GetStaticMethodID(env, platform, "take", "(J)[B");
    m_drop = (*env)->GetStaticMethodID(env, platform, "drop", "(J)V");
    m_call = (*env)->GetStaticMethodID(env, platform, "call", "(I[B)V");
    m_flag = (*env)->GetStaticMethodID(env, platform, "flag", "([B)Z");
    m_opened = (*env)->GetStaticMethodID(env, platform, "opened", "(I)V");
    set_variables(env);
    register_sync(env);
}

static JNIEnv *here(void) {
    JNIEnv *env = NULL;
    if (!platform || (*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) != JNI_OK) {
        __android_log_print(ANDROID_LOG_ERROR, "drain", "no Java bridge on this thread");
        return NULL;
    }
    return env;
}

static int threw(JNIEnv *env) {
    if (!(*env)->ExceptionCheck(env)) return 0;
    (*env)->ExceptionDescribe(env);
    (*env)->ExceptionClear(env);
    return 1;
}

static jbyteArray bytes(JNIEnv *env, const uint8_t *data, size_t len) {
    jbyteArray out = (*env)->NewByteArray(env, (jsize)len);
    if (out && len) (*env)->SetByteArrayRegion(env, out, 0, (jsize)len, (const jbyte *)data);
    return out;
}

uint64_t drain_android_request(const uint8_t *op, size_t on, const uint8_t *args, size_t an) {
    JNIEnv *env = here();
    if (!env) return 0;
    jbyteArray what = bytes(env, op, on), with = bytes(env, args, an);
    jlong id = (*env)->CallStaticLongMethod(env, platform, m_request, what, with);
    if (threw(env)) id = 0;
    (*env)->DeleteLocalRef(env, what);
    (*env)->DeleteLocalRef(env, with);
    return (uint64_t)id;
}

int32_t drain_android_poll(uint64_t id) {
    JNIEnv *env = here();
    if (!env) return 1;
    jint code = (*env)->CallStaticIntMethod(env, platform, m_poll, (jlong)id);
    return threw(env) ? 1 : code;
}

uint64_t drain_android_len(uint64_t id) {
    JNIEnv *env = here();
    if (!env) return 0;
    jint n = (*env)->CallStaticIntMethod(env, platform, m_len, (jlong)id);
    return threw(env) || n < 0 ? 0 : (uint64_t)n;
}

void drain_android_take(uint64_t id, uint8_t *out, size_t n) {
    JNIEnv *env = here();
    if (!env) return;
    jbyteArray got = (*env)->CallStaticObjectMethod(env, platform, m_take, (jlong)id);
    if (threw(env) || !got) return;
    size_t len = (size_t)(*env)->GetArrayLength(env, got);
    (*env)->GetByteArrayRegion(env, got, 0, (jsize)(len < n ? len : n), (jbyte *)out);
    (*env)->DeleteLocalRef(env, got);
}

void drain_android_drop(uint64_t id) {
    JNIEnv *env = here();
    if (!env) return;
    (*env)->CallStaticVoidMethod(env, platform, m_drop, (jlong)id);
    threw(env);
}

void drain_android_call(int32_t code, const uint8_t *data, size_t len) {
    JNIEnv *env = here();
    if (!env) return;
    jbyteArray got = bytes(env, data, len);
    if (!got) return;
    (*env)->CallStaticVoidMethod(env, platform, m_call, (jint)code, got);
    threw(env);
    (*env)->DeleteLocalRef(env, got);
}

void drain_android_opened(int32_t by) {
    JNIEnv *env = here();
    if (!env) return;
    (*env)->CallStaticVoidMethod(env, platform, m_opened, (jint)by);
    (void)threw(env);
}

int32_t drain_android_flag(const uint8_t *name, size_t n) {
    JNIEnv *env = here();
    if (!env) return 0;
    jbyteArray got = bytes(env, name, n);
    jboolean on = (*env)->CallStaticBooleanMethod(env, platform, m_flag, got);
    if (threw(env)) on = 0;
    (*env)->DeleteLocalRef(env, got);
    return on;
}
