// The desktop reader's rules for which images are fetched and how a page is prepared, for Java
// (`Images`), which does the fetching.
#include <jni.h>
#pragma clang diagnostic ignored "-Wunused-function"
#include "drain-images.h"

#define IMAGES(name) Java_com_pablopunk_drain_Images_##name

static jstring text(JNIEnv *env, const char *s) { return s ? (*env)->NewStringUTF(env, s) : NULL; }

JNIEXPORT jstring JNICALL IMAGES(prepareScript)(JNIEnv *env, jclass cls) {
    (void)cls;
    return text(env, DI_PREPARE);
}

// What the page reported, as the lines `drain.links.parse` reads.
JNIEXPORT jstring JNICALL IMAGES(report)(JNIEnv *env, jclass cls, jstring value) {
    (void)cls;
    const char *v = (*env)->GetStringUTFChars(env, value, NULL);
    static char wanted[500000];
    di_report(v, wanted, sizeof wanted);
    (*env)->ReleaseStringUTFChars(env, value, v);
    return text(env, wanted);
}

// `tracker`, or the host and the rest of the address, or null if it isn't one to fetch.
JNIEXPORT jobjectArray JNICALL IMAGES(address)(JNIEnv *env, jclass cls, jstring url) {
    (void)cls;
    const char *v = (*env)->GetStringUTFChars(env, url, NULL);
    di_url u;
    jobjectArray out = NULL;
    if (di_parse_url(v, &u)) {
        jclass string = (*env)->FindClass(env, "java/lang/String");
        out = (*env)->NewObjectArray(env, 3, string, NULL);
        char rest[DI_MAX_URL + 2];
        snprintf(rest, sizeof rest, "%s%.*s", u.rest_len && u.rest[0] == '/' ? "" : "/", u.rest_len, u.rest);
        (*env)->SetObjectArrayElement(env, out, 0, text(env, u.host));
        (*env)->SetObjectArrayElement(env, out, 1, text(env, rest));
        (*env)->SetObjectArrayElement(env, out, 2, text(env, di_known_tracker(&u) ? "tracker" : ""));
    }
    (*env)->ReleaseStringUTFChars(env, url, v);
    return out;
}

// The host's addresses with commas between, or null unless all of them are public.
JNIEXPORT jstring JNICALL IMAGES(resolve)(JNIEnv *env, jclass cls, jstring host) {
    (void)cls;
    const char *h = (*env)->GetStringUTFChars(env, host, NULL);
    char addresses[1024];
    int ok = di_resolve(h, addresses, sizeof addresses);
    (*env)->ReleaseStringUTFChars(env, host, h);
    return ok ? text(env, addresses) : NULL;
}

// `tracker`, a `data:` URI, or null for what isn't an image that may be shown.
JNIEXPORT jstring JNICALL IMAGES(data)(JNIEnv *env, jclass cls, jbyteArray body) {
    (void)cls;
    jsize n = (*env)->GetArrayLength(env, body);
    jbyte *b = (*env)->GetByteArrayElements(env, body, NULL);
    long w = 0, h = 0;
    const char *type = n <= DI_MAX_ONE ? di_sniff((const unsigned char *)b, (size_t)n, &w, &h) : NULL;
    jstring out = NULL;
    if (type && w > 0 && h > 0) {
        if (w <= 2 && h <= 2) out = text(env, "tracker");
        else if (w <= DI_MAX_SIDE && h <= DI_MAX_SIDE && (long long)w * h <= DI_MAX_ONE_PIXELS) {
            char *data = di_data_uri(type, (const unsigned char *)b, (size_t)n);
            out = text(env, data);
            free(data);
        }
    }
    (*env)->ReleaseByteArrayElements(env, body, b, JNI_ABORT);
    return out;
}
