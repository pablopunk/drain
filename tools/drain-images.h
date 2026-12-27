/* Remote images in mail: which may be fetched, the fetching, and putting them into the page.
 * Shared by drain-html-reader.c and .m. Mail is hostile and names these addresses.
 *
 * The web view never gets the network. A render reports the images the page wants; only when the
 * user asks does drain run `drain-html-reader images` (no web view at all), which reads addresses
 * on stdin and prints `URL<tab>data:...`, `URL<tab>tracker` or `URL<tab>failed` for each. Those
 * lines go back to the next render after the mail and a NUL.
 *
 * Fetching is by curl, config on stdin: https only, no token, cookie or referrer, redirects
 * followed here. Each hop's host is resolved first, refused unless every address it has is
 * public, and curl is pinned to those addresses (`resolve`), so a second DNS answer can't move
 * it somewhere else.
 *
 * DRAIN_IMAGES_TEST_HOOK is only ever defined by tests/test_images.py when it builds its own
 * copy; no shipped binary contains it and nothing at run time can turn it on. */
#ifndef DRAIN_IMAGES_H
#define DRAIN_IMAGES_H
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <ifaddrs.h>
#include <netdb.h>
#include <netinet/in.h>
#include <pthread.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/socket.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

extern char **environ;

#define DI_MAX_URL 4096
#define DI_MAX_IMAGES 100
#define DI_MAX_ONE (4 * 1024 * 1024)        /* bytes of one image */
#define DI_MAX_ALL (16 * 1024 * 1024)       /* bytes of all of a mail's */
#define DI_MAX_ONE_PIXELS 8000000LL
#define DI_MAX_ALL_PIXELS 40000000LL
#define DI_MAX_SIDE 8192
#define DI_SECONDS_ONE 10
#define DI_SECONDS_ALL 20
#define DI_REDIRECTS 3
#define DI_PARALLEL 6
/* What may follow the mail on the reader's stdin. */
#define DI_MAX_MAP (32 * 1024 * 1024)

/* Open trackers: never fetched, even when asked. A host also covers its subdomains. Only add
 * what serves nothing but tracking; a real image blocked here can't be had at all. */
static const char *const DI_TRACKER_HOSTS[] = {
    "google-analytics.com", "doubleclick.net", "mailtrack.io", "bananatag.com", "t.yesware.com",
    "mailstat.us", "r.superhuman.com", "emltrk.com", "pixel.wp.com", "px.ads.linkedin.com",
    "awstrack.me", "sidekickopen.com", "open.convertkit-mail.com", "open.convertkit-mail2.com",
};
/* Paths that mean "this mail was opened", on any host (many are on the sender's own domain). */
static const char *const DI_TRACKER_PATHS[] = {
    "/track/open",          /* Mailchimp, Mandrill */
    "/wf/open",             /* SendGrid */
    "/open.aspx",           /* Salesforce Marketing Cloud */
    "/trk/open",
    "/o.gif?",
    "/open.gif",
    "/pixel.gif",
    "/emimp/",              /* LinkedIn */
    "facebook.com/tr?",
};

/* The page's own side of it, run by drain in its script world before the picture is taken.
 * `lines` is what drain supplied. Returns `FLAG URL` lines for what the page wants and didn't
 * get: i an image, t tiny or a tracker, h hidden or a spacer, f failed. Whatever isn't supplied
 * becomes its alt text, or nothing, so no empty box stays. */
static const char *const DI_PREPARE =
"var map = new Map(), out = [], waiting = [];\n"
"lines.split('\\n').forEach(function (l) { var i = l.indexOf('\\t'); if (i > 0) map.set(l.slice(0, i), l.slice(i + 1)); });\n"
"var all = function (what) { return Array.prototype.slice.call(Document.prototype.querySelectorAll.call(document, what)); };\n"
"var remote = function (raw) {\n"
"  if (!/^\\s*(https?:)?\\/\\//i.test(raw)) return null;\n"
"  try { var u = new URL(raw.trim(), 'https://drain.invalid/'); u.hash = ''; return u.href; } catch (e) { return null; }\n"
"};\n"
"var hidden = function (e) {\n"
"  for (var up = 0; e && up < 200; up++, e = e.parentElement) { var s = getComputedStyle(e); if (s.display === 'none' || s.visibility === 'hidden' || +s.opacity === 0) return true; }\n"
"  return false;\n"
"};\n"
"var px = function (text) { var m = /^\\s*(\\d+(\\.\\d+)?)\\s*(px)?\\s*$/.exec(text || ''); return m ? +m[1] : null; };\n"
"var declared = function (e, name) {\n"
"  var css = null, max = null;\n"
"  try {\n"
"    var styles = e.computedStyleMap(), a = styles.get(name), b = styles.get('max-' + name);\n"
"    if (a && /px$/.test(a.toString())) css = parseFloat(a.toString());\n"
"    if (b && /px$/.test(b.toString())) max = parseFloat(b.toString());\n"
"  } catch (x) { css = px(e.style[name]); }\n"
"  if (max !== null && max <= 2) return max;\n"
"  return css !== null ? css : e.tagName === 'IMG' ? px(e.getAttribute(name)) : null;\n"
"};\n"
"var flag = function (e) {\n"
"  var w = declared(e, 'width'), h = declared(e, 'height');\n"
"  var thin = w !== null && w <= 2, flat = h !== null && h <= 2;\n"
"  if ((thin && (flat || h === null)) || (flat && w === null)) return 't';\n"
"  return thin || flat || hidden(e) ? 'h' : 'i';\n"
"};\n"
"var choose = function (set) {\n"
"  var found = [], at = 0;\n"
"  while (at < set.length && found.length < 50) {\n"
"    var m = /^[\\s,]*([^\\s]+)/.exec(set.slice(at));\n"
"    if (!m) break;\n"
"    at += m[0].length;\n"
"    var url = m[1], d = '';\n"
"    if (/,$/.test(url)) url = url.replace(/,+$/, '');\n"
"    else { var rest = /^[^,]*/.exec(set.slice(at))[0]; at += rest.length; d = rest.trim(); }\n"
"    found.push({ url: url, d: d, w: /w$/.test(d) ? parseFloat(d) : 0, x: /x$/.test(d) ? parseFloat(d) : 1 });\n"
"  }\n"
"  var wide = found.filter(function (c) { return c.w > 0; }).sort(function (a, b) { return a.w - b.w; });\n"
"  if (wide.length) return wide.filter(function (c) { return c.w >= 1360; })[0] || wide[wide.length - 1];\n"
"  found.sort(function (a, b) { return a.x - b.x; });\n"
"  return found.filter(function (c) { return c.x <= 2; }).pop() || found[0] || null;\n"
"};\n"
"var bare = function (img, f) {\n"
"  var alt = (img.getAttribute('alt') || '').trim(), link = img.closest('a[href]');\n"
"  var words = f === 'i' ? alt || (link && !link.textContent.trim() ? '[image]' : '') : '';\n"
"  if (words) { var s = Document.prototype.createElement.call(document, 'span'); s.textContent = words; img.replaceWith(s); }\n"
"  else { img.removeAttribute('src'); img.removeAttribute('srcset'); img.style.setProperty('display', 'none', 'important'); }\n"
"};\n"
"all('img').slice(0, 2000).forEach(function (img) { try {\n"
"  var picture = img.parentElement && img.parentElement.tagName === 'PICTURE' ? img.parentElement : null;\n"
"  var sources = picture ? Array.prototype.filter.call(picture.children, function (c) { return c.tagName === 'SOURCE'; }) : [];\n"
"  var src = (img.getAttribute('src') || '').trim(), set = '';\n"
"  sources.some(function (s) { var m = s.getAttribute('media'); if (m && !matchMedia(m).matches) return false; set = s.getAttribute('srcset') || ''; return !!set; });\n"
"  var pick = choose(set || img.getAttribute('srcset') || '');\n"
"  if (!pick || !(remote(pick.url) || /^cid:/i.test(pick.url))) pick = { url: src, d: '' };\n"
"  var cid = /^\\s*cid:/i.test(pick.url), url = remote(pick.url);\n"
"  if (cid) { url = pick.url.trim().slice(4); try { url = decodeURIComponent(url); } catch (e) {} url = 'cid:' + url; }\n"
"  if (!url && /^data:/i.test(src)) { waiting.push(img.decode().catch(function () { bare(img, 'i'); })); return; }\n"
"  var f = flag(img), got = url ? map.get(url) : null;\n"
"  sources.forEach(function (s) { s.remove(); });\n"
"  if (got && got.startsWith('data:')) {\n"
"    img.removeAttribute('srcset');\n"
"    img.setAttribute('src', got);\n"
"    if (pick.d) img.setAttribute('srcset', got + ' ' + pick.d);\n"
"    waiting.push(img.decode().catch(function () { bare(img, f); }));\n"
"    return;\n"
"  }\n"
"  if (url && !cid) out.push((got === 'tracker' ? 't' : got === 'failed' ? 'f' : f) + ' ' + url);\n"
"  bare(img, f);\n"
"} catch (x) {} });\n"
"all('body, body *').slice(0, 5000).forEach(function (e) { try {\n"
"  var value = getComputedStyle(e).backgroundImage;\n"
"  if (value.indexOf('url(') < 0) return;\n"
"  var changed = false;\n"
"  var next = value.replace(/url\\(\"((?:[^\"\\\\]|\\\\.)*)\"\\)/g, function (whole, inner) {\n"
"    var url = remote(e.getAttribute('background') || '') || remote(inner.replace(/\\\\(.)/g, '$1'));\n"
"    if (!url) return whole;\n"
"    changed = true;\n"
"    var f = flag(e), got = map.get(url);\n"
"    if (got && got.startsWith('data:')) { var i = new Image(); i.src = got; waiting.push(i.decode().catch(function () {})); return 'url(\"' + got + '\")'; }\n"
"    out.push((got === 'tracker' ? 't' : got === 'failed' ? 'f' : f) + ' ' + url);\n"
"    return 'none';\n"
"  });\n"
"  if (changed) e.style.setProperty('background-image', next, 'important');\n"
"} catch (x) {} });\n"
"await Promise.race([Promise.all(waiting), new Promise(function (done) { setTimeout(done, 5000); })]);\n"
"return out.slice(0, 1000).join('\\n');\n";

/* ---- addresses ---- */

typedef struct {
    char host[256];
    const char *rest;   /* path and query, inside the given URL */
    int rest_len;
} di_url;

/* Strict on purpose, so curl can't read the address differently: a named host (no IP literal, no
 * userinfo), the usual port, printable ASCII. `http` is read as `https`. */
static int di_parse_url(const char *url, di_url *out) {
    size_t n = strlen(url), at;
    if (n > DI_MAX_URL) return 0;
    for (size_t i = 0; i < n; i++) if ((unsigned char)url[i] < 0x21 || (unsigned char)url[i] > 0x7e || url[i] == '\\') return 0;
    if (strncasecmp(url, "https://", 8) == 0) at = 8;
    else if (strncasecmp(url, "http://", 7) == 0) at = 7;
    else return 0;
    size_t h = 0;
    while (url[at] && !strchr("/?#:", url[at])) {
        char c = url[at++];
        if (c >= 'A' && c <= 'Z') c += 32;
        if (!((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '-' || c == '.' || c == '_') || h >= 253) return 0;
        out->host[h++] = c;
    }
    out->host[h] = 0;
    if (url[at] == ':') {
        if (strncmp(url + at, ":443", 4) == 0) at += 4;
        else if (strncmp(url + at, ":80", 3) == 0) at += 3;
        else return 0;
        if (url[at] && !strchr("/?#", url[at])) return 0;
    }
    const char *dot = strrchr(out->host, '.');
    /* The last label starts with a letter, which no form of an IPv4 address does. */
    if (!dot || out->host[0] == '.' || !(dot[1] >= 'a' && dot[1] <= 'z')) return 0;
    out->rest = url + at;
    out->rest_len = (int)strcspn(url + at, "#");
    return 1;
}

static int di_known_tracker(const di_url *u) {
    size_t n = strlen(u->host);
    for (size_t i = 0; i < sizeof DI_TRACKER_HOSTS / sizeof *DI_TRACKER_HOSTS; i++) {
        size_t h = strlen(DI_TRACKER_HOSTS[i]);
        if (n >= h && strcmp(u->host + n - h, DI_TRACKER_HOSTS[i]) == 0 && (n == h || u->host[n - h - 1] == '.')) return 1;
    }
    char path[DI_MAX_URL + 300];
    snprintf(path, sizeof path, "/%s%.*s", u->host, u->rest_len, u->rest);
    for (char *c = path; *c; c++) if (*c >= 'A' && *c <= 'Z') *c += 32;
    for (size_t i = 0; i < sizeof DI_TRACKER_PATHS / sizeof *DI_TRACKER_PATHS; i++)
        if (strstr(path, DI_TRACKER_PATHS[i])) return 1;
    return 0;
}

/* Whether `b` begins with the first `bits` bits of `prefix`. */
static int di_in(const unsigned char *b, const unsigned char *prefix, int bits) {
    if (memcmp(b, prefix, bits / 8)) return 0;
    return bits % 8 == 0 || ((b[bits / 8] ^ prefix[bits / 8]) >> (8 - bits % 8)) == 0;
}

static int di_public4(const unsigned char *b) {
    static const struct { unsigned char p[4]; int bits; } no[] = {
        {{0}, 8}, {{10}, 8}, {{100, 64}, 10}, {{127}, 8}, {{169, 254}, 16}, {{172, 16}, 12}, {{192, 0, 0}, 24},
        {{192, 0, 2}, 24}, {{192, 88, 99}, 24}, {{192, 168}, 16}, {{198, 18}, 15}, {{198, 51, 100}, 24},
        {{203, 0, 113}, 24}, {{224}, 4}, {{240}, 4},
    };
    for (size_t i = 0; i < sizeof no / sizeof *no; i++) if (di_in(b, no[i].p, no[i].bits)) return 0;
    return 1;
}

/* Only global unicast (2000::/3), less what tunnels to an IPv4 address or is set aside. */
static int di_public6(const unsigned char *b) {
    static const unsigned char global[16] = {0x20}, ietf[16] = {0x20, 0x01}, doc[16] = {0x20, 0x01, 0x0d, 0xb8},
        six4[16] = {0x20, 0x02}, doc2[16] = {0x3f, 0xff}, nat64[16] = {0, 0x64, 0xff, 0x9b};
    if (di_in(b, nat64, 96)) return di_public4(b + 12);
    if (!di_in(b, global, 3)) return 0;
    return !di_in(b, ietf, 23) && !di_in(b, doc, 32) && !di_in(b, six4, 16) && !di_in(b, doc2, 20);
}

static const unsigned char *di_bytes(const struct sockaddr *a, int *len) {
    if (a->sa_family == AF_INET) { *len = 4; return (const unsigned char *)&((const struct sockaddr_in *)a)->sin_addr; }
    if (a->sa_family == AF_INET6) { *len = 16; return (const unsigned char *)&((const struct sockaddr_in6 *)a)->sin6_addr; }
    *len = 0;
    return NULL;
}

/* A public address can still be a neighbour: refuse what is on one of this machine's networks. */
static int di_on_link(const unsigned char *b, int len, int family) {
    struct ifaddrs *list = NULL;
    if (getifaddrs(&list)) return 0;
    int found = 0;
    for (struct ifaddrs *i = list; i && !found; i = i->ifa_next) {
        if (!i->ifa_addr || !i->ifa_netmask || i->ifa_addr->sa_family != family) continue;
        int n, m;
        const unsigned char *own = di_bytes(i->ifa_addr, &n);
        /* macOS leaves the netmask's family unset, so read it as the address's. */
        struct sockaddr_storage mask;
        memset(&mask, 0, sizeof mask);
        memcpy(&mask, i->ifa_netmask, family == AF_INET ? sizeof(struct sockaddr_in) : sizeof(struct sockaddr_in6));
        mask.ss_family = family;
        const unsigned char *bits = di_bytes((struct sockaddr *)&mask, &m);
        int same = 1, any = 0;
        for (int k = 0; k < len; k++) {
            if (bits[k]) any = 1;
            if ((own[k] & bits[k]) != (b[k] & bits[k])) same = 0;
        }
        found = same && any;
    }
    freeifaddrs(list);
    return found;
}

static int di_public(const struct sockaddr *a) {
    int len;
    const unsigned char *b = di_bytes(a, &len);
    if (!b) return 0;
    if (!(len == 4 ? di_public4(b) : di_public6(b))) return 0;
    return !di_on_link(b, len, a->sa_family);
}

__attribute__((unused)) static int di_public_text(const char *text) {
    struct sockaddr_in v4 = {0};
    struct sockaddr_in6 v6 = {0};
    if (inet_pton(AF_INET, text, &v4.sin_addr) == 1) { v4.sin_family = AF_INET; return di_public((struct sockaddr *)&v4); }
    if (inet_pton(AF_INET6, text, &v6.sin6_addr) == 1) { v6.sin6_family = AF_INET6; return di_public((struct sockaddr *)&v6); }
    return 0;
}

/* The `resolve` list for curl, or nothing when the host has no address or any private one. */
static int di_resolve(const char *host, char *out, size_t size) {
    struct addrinfo hints = {0}, *found = NULL;
    hints.ai_socktype = SOCK_STREAM;
    if (getaddrinfo(host, "443", &hints, &found)) return 0;
    size_t used = 0;
    int ok = 1;
    for (struct addrinfo *a = found; a && ok; a = a->ai_next) {
        char text[INET6_ADDRSTRLEN];
        int len;
        const unsigned char *b = di_bytes(a->ai_addr, &len);
        if (!di_public(a->ai_addr) || !inet_ntop(a->ai_family, b, text, sizeof text)) ok = 0;
        else if (used + INET6_ADDRSTRLEN + 4 < size)
            used += snprintf(out + used, size - used, len == 16 ? "%s[%s]" : "%s%s", used ? "," : "", text);
    }
    freeaddrinfo(found);
    return ok && used > 0;
}

/* ---- pictures ---- */

static unsigned di_be(const unsigned char *b, int n) { unsigned v = 0; for (int i = 0; i < n; i++) v = v << 8 | b[i]; return v; }
static unsigned di_le(const unsigned char *b, int n) { unsigned v = 0; for (int i = n; i-- > 0;) v = v << 8 | b[i]; return v; }

/* The type and size of a PNG, JPEG, GIF or WebP, by its content; NULL for anything else. */
static const char *di_sniff(const unsigned char *b, size_t n, long *w, long *h) {
    if (n >= 24 && !memcmp(b, "\x89PNG\r\n\x1a\n", 8) && !memcmp(b + 12, "IHDR", 4)) {
        *w = di_be(b + 16, 4); *h = di_be(b + 20, 4); return "png";
    }
    if (n >= 10 && (!memcmp(b, "GIF87a", 6) || !memcmp(b, "GIF89a", 6))) {
        *w = di_le(b + 6, 2); *h = di_le(b + 8, 2); return "gif";
    }
    if (n >= 4 && b[0] == 0xff && b[1] == 0xd8 && b[2] == 0xff) {
        size_t at = 2;
        while (at + 9 < n) {
            if (b[at] != 0xff) return NULL;
            unsigned char m = b[at + 1];
            if (m == 0xff) { at++; continue; }
            if (m == 0x01 || (m >= 0xd0 && m <= 0xd8)) { at += 2; continue; }
            if (m >= 0xc0 && m <= 0xcf && m != 0xc4 && m != 0xc8 && m != 0xcc) {
                *h = di_be(b + at + 5, 2); *w = di_be(b + at + 7, 2); return "jpeg";
            }
            size_t len = di_be(b + at + 2, 2);
            if (len < 2) return NULL;
            at += 2 + len;
        }
        return NULL;
    }
    if (n >= 30 && !memcmp(b, "RIFF", 4) && !memcmp(b + 8, "WEBP", 4)) {
        if (!memcmp(b + 12, "VP8 ", 4)) { *w = di_le(b + 26, 2) & 0x3fff; *h = di_le(b + 28, 2) & 0x3fff; return "webp"; }
        if (!memcmp(b + 12, "VP8L", 4)) { unsigned v = di_le(b + 21, 4); *w = (v & 0x3fff) + 1; *h = ((v >> 14) & 0x3fff) + 1; return "webp"; }
        if (!memcmp(b + 12, "VP8X", 4)) { *w = di_le(b + 24, 3) + 1; *h = di_le(b + 27, 3) + 1; return "webp"; }
    }
    return NULL;
}

static char *di_data_uri(const char *type, const unsigned char *b, size_t n) {
    static const char set[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    char *out = malloc(n / 3 * 4 + 64);
    if (!out) return NULL;
    char *at = out + sprintf(out, "data:image/%s;base64,", type);
    for (size_t i = 0; i < n; i += 3) {
        unsigned v = b[i] << 16 | (i + 1 < n ? b[i + 1] << 8 : 0) | (i + 2 < n ? b[i + 2] : 0);
        *at++ = set[v >> 18];
        *at++ = set[(v >> 12) & 63];
        *at++ = i + 1 < n ? set[(v >> 6) & 63] : '=';
        *at++ = i + 2 < n ? set[v & 63] : '=';
    }
    *at = 0;
    return out;
}

/* ---- fetching ---- */

static struct {
    pthread_mutex_t lock, spawning;
    char *url[DI_MAX_IMAGES];
    char *result[DI_MAX_IMAGES];
    int count, next, done;
    long long bytes, pixels;
    double until;
} di = { .lock = PTHREAD_MUTEX_INITIALIZER, .spawning = PTHREAD_MUTEX_INITIALIZER };

static double di_now(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec + t.tv_nsec / 1e9;
}

/* Runs curl with `config` on its stdin and returns what it printed, or NULL past `limit`. */
static unsigned char *di_curl(const char *config, size_t limit, size_t *len) {
    int in[2], out[2];
    pid_t pid;
    char *argv[] = {"curl", "-q", "-K", "-", NULL};
    /* Under a lock, so no other child inherits these pipes before they close on exec. */
    pthread_mutex_lock(&di.spawning);
    int piped = pipe(in) == 0 && pipe(out) == 0, started = 0;
    if (piped) {
        for (int i = 0; i < 2; i++) { fcntl(in[i], F_SETFD, FD_CLOEXEC); fcntl(out[i], F_SETFD, FD_CLOEXEC); }
        posix_spawn_file_actions_t actions;
        posix_spawn_file_actions_init(&actions);
        posix_spawn_file_actions_adddup2(&actions, in[0], 0);
        posix_spawn_file_actions_adddup2(&actions, out[1], 1);
        posix_spawn_file_actions_addopen(&actions, 2, "/dev/null", O_WRONLY, 0);
        started = posix_spawnp(&pid, "curl", &actions, NULL, argv, environ) == 0;
        posix_spawn_file_actions_destroy(&actions);
        close(in[0]);
        close(out[1]);
    }
    pthread_mutex_unlock(&di.spawning);
    if (!started) { if (piped) { close(in[1]); close(out[0]); } return NULL; }
    size_t todo = strlen(config), sent = 0;
    while (sent < todo) {
        ssize_t n = write(in[1], config + sent, todo - sent);
        if (n <= 0) break;
        sent += n;
    }
    close(in[1]);
    size_t size = 65536, used = 0;
    unsigned char *body = malloc(size + 1);
    while (body) {
        if (used == size) {
            if (size >= limit) { free(body); body = NULL; break; }
            size *= 2;
            unsigned char *more = realloc(body, size + 1);
            if (!more) free(body);
            body = more;
            continue;
        }
        ssize_t n = read(out[0], body + used, size - used);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) break;
        used += n;
    }
    close(out[0]);
    if (!body) kill(pid, SIGKILL);
    int status = 0;
    while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {}
    if (body && (!WIFEXITED(status) || WEXITSTATUS(status) != 0)) { free(body); body = NULL; }
    if (body) { body[used] = 0; *len = used; }
    return body;
}

/* A value in quotes for curl's config. Addresses are printable ASCII without backslashes. */
static void di_quoted(char *out, size_t size, const char *value) {
    size_t at = 0;
    for (; *value && at + 3 < size; value++) {
        if (*value == '"' || *value == '\\') out[at++] = '\\';
        out[at++] = *value;
    }
    out[at] = 0;
}

/* One image: `data:...`, or "tracker" or "failed". */
static char *di_fetch(const char *first) {
    char url[DI_MAX_URL + 1];
    double until = di_now() + DI_SECONDS_ONE;
    if (until > di.until) until = di.until;
    if (strlen(first) > DI_MAX_URL) return strdup("failed");
    strcpy(url, first);
    for (int hop = 0; hop <= DI_REDIRECTS; hop++) {
        di_url u;
        if (!di_parse_url(url, &u)) break;
        if (di_known_tracker(&u)) return strdup("tracker");
        const char *scheme = "https";
        char port[8] = "443", addresses[1024];
#ifdef DRAIN_IMAGES_TEST_HOOK
        /* A stand-in DNS: `*.public.test` and `*.example` are the local fake server, and
         * `*.inside.test` answers with a private address, which the real check then sees. */
        size_t n = strlen(u.host);
        const char *fake = getenv("DRAIN_TEST_IMAGE_PORT");
        if (fake && ((n > 12 && !strcmp(u.host + n - 12, ".public.test")) || (n > 8 && !strcmp(u.host + n - 8, ".example")))) {
            scheme = "http";
            snprintf(port, sizeof port, "%s", fake);
            strcpy(addresses, "127.0.0.1");
        } else if (n > 12 && !strcmp(u.host + n - 12, ".inside.test")) {
            if (!di_public_text("10.1.2.3")) break;
            strcpy(addresses, "10.1.2.3");
        } else
#endif
        if (!di_resolve(u.host, addresses, sizeof addresses)) break;
        int left = (int)(until - di_now() + 0.999);
        if (left <= 0) break;
        char target[DI_MAX_URL + 300], quoted[2 * DI_MAX_URL + 600], config[2 * DI_MAX_URL + 2400];
        const char *rest = u.rest_len && u.rest[0] == '/' ? "" : "/";
        snprintf(target, sizeof target, "%s://%s:%s%s%.*s", scheme, u.host, port, rest, u.rest_len, u.rest);
        di_quoted(quoted, sizeof quoted, target);
        /* `noproxy`: a proxy would resolve the name itself, undoing the check and the pin. */
        snprintf(config, sizeof config,
                 "silent\ngloboff\nproto = \"=%s\"\nnoproxy = \"*\"\nconnect-timeout = 5\nmax-time = %d\nmax-filesize = %d\n"
                 "user-agent = \"Mozilla/5.0\"\nheader = \"Accept: image/webp,image/png,image/jpeg,image/gif\"\n"
                 "resolve = \"%s:%s:%s\"\nwrite-out = \"\\n%%{http_code} %%{redirect_url}\"\nurl = \"%s\"\n",
                 scheme, left, DI_MAX_ONE, u.host, port, addresses, quoted);
        size_t len = 0;
        unsigned char *body = di_curl(config, DI_MAX_ONE + DI_MAX_URL + 64, &len);
        if (!body) break;
        size_t at = len;
        while (at > 0 && body[at - 1] != '\n') at--;
        if (at == 0) { free(body); break; }
        int code = atoi((char *)body + at);
        if (code == 301 || code == 302 || code == 303 || code == 307 || code == 308) {
            const char *next = strchr((char *)body + at, ' ');
            int fits = next && strlen(next + 1) <= DI_MAX_URL && next[1];
            if (fits) strcpy(url, next + 1);
            free(body);
            if (!fits) break;
            continue;
        }
        size_t bytes = at - 1;
        long w = 0, h = 0;
        const char *type = code == 200 && bytes <= DI_MAX_ONE ? di_sniff(body, bytes, &w, &h) : NULL;
        char *result = NULL;
        if (type && w > 0 && h > 0 && w <= 2 && h <= 2) result = strdup("tracker");
        else if (type && w > 0 && h > 0 && w <= DI_MAX_SIDE && h <= DI_MAX_SIDE && (long long)w * h <= DI_MAX_ONE_PIXELS) {
            pthread_mutex_lock(&di.lock);
            int room = di.bytes + (long long)bytes <= DI_MAX_ALL && di.pixels + (long long)w * h <= DI_MAX_ALL_PIXELS;
            if (room) { di.bytes += bytes; di.pixels += (long long)w * h; }
            pthread_mutex_unlock(&di.lock);
            if (room) result = di_data_uri(type, body, bytes);
        }
        free(body);
        return result ? result : strdup("failed");
    }
    return strdup("failed");
}

static void *di_worker(void *unused) {
    (void)unused;
    for (;;) {
        pthread_mutex_lock(&di.lock);
        int i = di.next < di.count && di_now() < di.until ? di.next++ : -1;
        pthread_mutex_unlock(&di.lock);
        if (i < 0) return NULL;
        char *result = di_fetch(di.url[i]);
        pthread_mutex_lock(&di.lock);
        di.result[i] = result;
        di.done++;
        pthread_mutex_unlock(&di.lock);
    }
}

/* `drain-html-reader images`: addresses on stdin, one a line. Never returns. */
static void di_main(void) {
    signal(SIGPIPE, SIG_IGN);
    static char line[DI_MAX_URL + 2];
    while (di.count < DI_MAX_IMAGES && fgets(line, sizeof line, stdin)) {
        size_t n = strcspn(line, "\n");
        if (line[n] != '\n' && n > DI_MAX_URL) break;
        line[n] = 0;
        if (n == 0 || strchr(line, '\t')) continue;
        int known = 0;
        for (int i = 0; i < di.count; i++) if (!strcmp(di.url[i], line)) known = 1;
        if (!known) di.url[di.count++] = strdup(line);
    }
    di.until = di_now() + DI_SECONDS_ALL;
    for (int i = 0; i < DI_PARALLEL && i < di.count; i++) {
        pthread_t thread;
        if (pthread_create(&thread, NULL, di_worker, NULL) == 0) pthread_detach(thread);
    }
    for (;;) {
        pthread_mutex_lock(&di.lock);
        int finished = di.done == di.count || di_now() >= di.until;
        if (finished) break;
        pthread_mutex_unlock(&di.lock);
        struct timespec pause = {0, 20000000};
        nanosleep(&pause, NULL);
    }
    /* The lock stays held: nothing changes while this prints. */
    for (int i = 0; i < di.count; i++) printf("%s\t%s\n", di.url[i], di.result[i] ? di.result[i] : "failed");
    fflush(stdout);
    _exit(0);
}

/* ---- the render's side ---- */

/* What follows the mail: lines of `key<tab>value`, the value an image as a base64 `data:` URI, or
 * "tracker" or "failed". Anything else refuses the whole input. */
__attribute__((unused)) static int di_valid_map(const char *map, size_t n) {
    static const char *const types[] = {"png", "jpeg", "gif", "webp"};
    size_t at = 0;
    while (at < n) {
        const char *end = memchr(map + at, '\n', n - at);
        if (!end) return 0;
        const char *tab = memchr(map + at, '\t', end - (map + at));
        if (!tab || tab == map + at) return 0;
        const char *value = tab + 1;
        size_t len = end - value;
        int ok = (len == 7 && !memcmp(value, "tracker", 7)) || (len == 6 && !memcmp(value, "failed", 6));
        for (int t = 0; t < 4 && !ok; t++) {
            char head[32];
            size_t h = snprintf(head, sizeof head, "data:image/%s;base64,", types[t]);
            if (len < h || memcmp(value, head, h)) continue;
            ok = 1;
            for (size_t i = h; i < len; i++) {
                char c = value[i];
                if (!((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '+' || c == '/' || c == '=')) ok = 0;
            }
        }
        if (!ok) return 0;
        at = end - map + 1;
    }
    return 1;
}

/* Turns what DI_PREPARE returned into header lines: `image URL` for each that may be fetched,
 * then `trackers N` and `failed N` when there are any. Writes into `out`, which holds `size`. */
__attribute__((unused)) static void di_report(const char *found, char *out, size_t size) {
    static const char order[] = "ifth";
    struct { const char *url; int len; int flags; } seen[1000];
    int count = 0;
    for (const char *line = found; *line;) {
        const char *end = strchr(line, '\n');
        int n = end ? (int)(end - line) : (int)strlen(line);
        const char *flag = n > 2 && line[1] == ' ' ? strchr(order, line[0]) : NULL;
        if (flag && *flag && n - 2 <= DI_MAX_URL) {
            int i = 0;
            while (i < count && !(seen[i].len == n - 2 && !memcmp(seen[i].url, line + 2, n - 2))) i++;
            if (i == count && count < 1000) { seen[count].url = line + 2; seen[count].len = n - 2; seen[count++].flags = 0; }
            if (i < count) seen[i].flags |= 1 << (flag - order);
        }
        line += n + (end ? 1 : 0);
    }
    size_t used = 0;
    int images = 0, trackers = 0, failed = 0;
    out[0] = 0;
    for (int i = 0; i < count; i++) {
        char url[DI_MAX_URL + 1];
        memcpy(url, seen[i].url, seen[i].len);
        url[seen[i].len] = 0;
        di_url u;
        int readable = di_parse_url(url, &u);
        if ((readable && di_known_tracker(&u)) || (seen[i].flags & (4 | 1 | 2)) == 4) trackers++;
        else if (seen[i].flags & 2) failed++;
        else if (readable && (seen[i].flags & 1) && images < DI_MAX_IMAGES && used + seen[i].len + 64 < size) {
            images++;
            used += snprintf(out + used, size - used, "image %s\n", url);
        }
    }
    if (trackers && used + 32 < size) used += snprintf(out + used, size - used, "trackers %d\n", trackers);
    if (failed && used + 32 < size) snprintf(out + used, size - used, "failed %d\n", failed);
}
#endif
