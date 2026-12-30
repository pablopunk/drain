package com.pablopunk.drain;

import android.graphics.BitmapFactory;
import android.util.Base64;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicInteger;
import javax.net.ssl.SSLParameters;
import javax.net.ssl.SSLSocket;
import javax.net.ssl.SSLSocketFactory;

/**
 * A mail's remote images, as on the desktop (tools/drain-images.h, through jni/images.c): https
 * only, no cookie or referrer, redirects followed here, and every hop's host resolved first,
 * refused unless all its addresses are public, and connected to at one of those addresses, so a
 * second DNS answer can't move it.
 */
final class Images {
    private static final int MOST = 100, ONE = 4 * 1024 * 1024, ALL = 16 * 1024 * 1024, REDIRECTS = 3;
    private static final long ALL_PIXELS = 40_000_000L;
    private static final ExecutorService fetches = Executors.newFixedThreadPool(6);

    static {
        System.loadLibrary("drainimages");
    }

    static native String prepareScript();
    static native String report(String found);
    private static native String[] address(String url);
    private static native String resolve(String host);
    private static native String data(byte[] body);

    static void fetch(String mail, String[] urls) {
        String[] asked = urls.length > MOST ? Arrays.copyOf(urls, MOST) : urls;
        String[] results = new String[asked.length];
        AtomicInteger left = new AtomicInteger(asked.length);
        long[] room = {ALL, ALL_PIXELS};
        long deadline = System.nanoTime() + 20_000_000_000L;
        for (int i = 0; i < asked.length; i++) {
            int at = i;
            fetches.execute(() -> {
                results[at] = System.nanoTime() < deadline ? one(asked[at], deadline, room) : "failed";
                if (left.decrementAndGet() != 0) return;
                StringBuilder reply = new StringBuilder(mail).append('\n').append(String.join(" ", urls)).append('\n');
                for (int k = 0; k < asked.length; k++) reply.append(asked[k]).append('\t').append(results[k]).append('\n');
                Platform.tell(Platform.IN_IMAGES, reply.toString());
            });
        }
    }

    /** One image: `data:...`, or `tracker` or `failed`. `room` holds the bytes and pixels left. */
    private static String one(String url, long deadline, long[] room) {
        long until = Math.min(System.nanoTime() + 10_000_000_000L, deadline);
        try {
            for (int hop = 0; hop <= REDIRECTS; hop++) {
                String[] u = address(url);
                if (u == null) break;
                if (u[2].equals("tracker")) return "tracker";
                String addresses = resolve(u[0]);
                if (addresses == null) break;
                byte[] reply = pinned(u[0], u[1], addresses.split(",")[0].replace("[", "").replace("]", ""), until);
                String whole = new String(reply, StandardCharsets.ISO_8859_1);
                int end = whole.indexOf("\r\n\r\n");
                if (end < 0) break;
                String[] lines = whole.substring(0, end).split("\r\n");
                String[] status = lines[0].split(" ");
                int code = status.length > 1 ? Integer.parseInt(status[1]) : 0;
                if (code == 301 || code == 302 || code == 303 || code == 307 || code == 308) {
                    String next = null;
                    for (String line : lines)
                        if (line.regionMatches(true, 0, "location:", 0, 9)) next = line.substring(9).trim();
                    if (next == null) break;
                    url = URI.create(url).resolve(next).toString();
                    continue;
                }
                byte[] body = Arrays.copyOfRange(reply, end + 4, reply.length);
                String found = code == 200 ? data(body) : null;
                if (found == null) break;
                if (found.equals("tracker")) return found;
                BitmapFactory.Options size = new BitmapFactory.Options();
                size.inJustDecodeBounds = true;
                BitmapFactory.decodeByteArray(body, 0, body.length, size);
                long pixels = (long) Math.max(size.outWidth, 0) * Math.max(size.outHeight, 0);
                synchronized (room) {
                    if (room[0] < body.length || room[1] < pixels) return "failed";
                    room[0] -= body.length;
                    room[1] -= pixels;
                }
                return found;
            }
        } catch (IOException | RuntimeException e) {
            return "failed";
        }
        return "failed";
    }

    private static int millis(long until) throws IOException {
        long left = (until - System.nanoTime()) / 1_000_000;
        if (left <= 0) throw new IOException("out of time");
        return (int) left;
    }

    /** GETs `rest` of `host` from `address`, and returns the whole reply, headers included. */
    private static byte[] pinned(String host, String rest, String address, long until) throws IOException {
        try (Socket plain = new Socket()) {
            plain.connect(new InetSocketAddress(InetAddress.getByName(address), 443), millis(until));
            plain.setSoTimeout(millis(until));
            try (SSLSocket tls = (SSLSocket) ((SSLSocketFactory) SSLSocketFactory.getDefault())
                    .createSocket(plain, host, 443, true)) {
                SSLParameters check = tls.getSSLParameters();
                check.setEndpointIdentificationAlgorithm("HTTPS");
                tls.setSSLParameters(check);
                // HTTP/1.0, so the body comes whole and the connection ends it.
                tls.getOutputStream().write(("GET " + rest + " HTTP/1.0\r\nHost: " + host
                        + "\r\nUser-Agent: Mozilla/5.0\r\nAccept: image/webp,image/png,image/jpeg,image/gif\r\n"
                        + "Connection: close\r\n\r\n").getBytes(StandardCharsets.US_ASCII));
                ByteArrayOutputStream got = new ByteArrayOutputStream();
                InputStream in = tls.getInputStream();
                byte[] chunk = new byte[65536];
                for (int n; (n = in.read(chunk)) > 0;) {
                    got.write(chunk, 0, n);
                    if (got.size() > ONE + 65536) throw new IOException("too big");
                    plain.setSoTimeout(millis(until));
                }
                return got.toByteArray();
            }
        }
    }
}
