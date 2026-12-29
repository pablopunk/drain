// Blood -> Java: `drain_jni_call(code, bytes)` runs `MainActivity.fromBlood` on the
// caller's thread (BloodView's render thread, which is already attached to the VM).
#include <android/log.h>
#include <jni.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/syscall.h>
#include <sys/utsname.h>
#include <unistd.h>

// Blood picks `struct stat`'s layout and `open`'s flags by asking `uname` for the CPU. On the
// x86 emulator the translated library is told x86_64, and every `stat` is then misread.
__attribute__((visibility("hidden"))) int uname(struct utsname *u) {
    if (syscall(__NR_uname, u)) return -1;
    strcpy(u->machine, "aarch64");
    return 0;
}

static JavaVM *vm;
static jclass activity;
static jmethodID from_blood;

// Sets MainActivity's `variables` in this library's C library. It is not Java's when the arm64
// library runs translated on an x86 emulator, so `Os.setenv` alone would not reach Blood.
static void set_variables(JNIEnv *env) {
    jmethodID get = (*env)->GetStaticMethodID(env, activity, "variables", "()[Ljava/lang/String;");
    jobjectArray pairs = get ? (*env)->CallStaticObjectMethod(env, activity, get) : NULL;
    if (!pairs) return;
    for (jsize i = 0; i + 1 < (*env)->GetArrayLength(env, pairs); i += 2) {
        jstring name = (*env)->GetObjectArrayElement(env, pairs, i);
        jstring value = (*env)->GetObjectArrayElement(env, pairs, i + 1);
        const char *n = (*env)->GetStringUTFChars(env, name, NULL);
        const char *v = (*env)->GetStringUTFChars(env, value, NULL);
        setenv(n, v, 1);
        // The x86 emulator's ARM translator resolves a program's argv[0] against the working
        // directory, so a program found on PATH only starts from the directory holding it.
        if (!strcmp(n, "DRAIN_BIN") && chdir(v)) __android_log_print(ANDROID_LOG_ERROR, "drain", "chdir failed");
        (*env)->ReleaseStringUTFChars(env, name, n);
        (*env)->ReleaseStringUTFChars(env, value, v);
    }
}

// Called from JNI_OnLoad, the one moment FindClass sees the app's class loader.
void drain_jni_init(uint64_t java_vm) {
    vm = (JavaVM *)(uintptr_t)java_vm;
    JNIEnv *env = NULL;
    if ((*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) != JNI_OK) return;
    jclass cls = (*env)->FindClass(env, "com/pablopunk/drain/MainActivity");
    if (!cls) return;
    activity = (*env)->NewGlobalRef(env, cls);
    from_blood = (*env)->GetStaticMethodID(env, activity, "fromBlood", "(I[B)V");
    set_variables(env);
}

void drain_jni_call(int32_t code, const uint8_t *data, size_t len) {
    JNIEnv *env = NULL;
    if (!from_blood || (*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) != JNI_OK) {
        __android_log_print(ANDROID_LOG_ERROR, "drain", "no Java bridge for call %d", code);
        return;
    }
    jbyteArray bytes = (*env)->NewByteArray(env, (jsize)len);
    if (!bytes) return;
    if (len) (*env)->SetByteArrayRegion(env, bytes, 0, (jsize)len, (const jbyte *)data);
    (*env)->CallStaticVoidMethod(env, activity, from_blood, (jint)code, bytes);
    if ((*env)->ExceptionCheck(env)) (*env)->ExceptionDescribe(env), (*env)->ExceptionClear(env);
    (*env)->DeleteLocalRef(env, bytes);
}
