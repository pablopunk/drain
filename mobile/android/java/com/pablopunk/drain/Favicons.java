package com.pablopunk.drain;

import android.util.Log;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.ConnectException;
import java.net.NoRouteToHostException;
import java.net.URL;
import java.net.UnknownHostException;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import javax.net.ssl.HttpsURLConnection;

/**
 * Senders' favicons, fetched as the desktop's `FETCH_SCRIPT` does (favicon.blood): straight from
 * each site, so only its name leaves the phone, https all the way, no cookie, at most 1 MiB and
 * 8 seconds a file. The touch icon first, a PNG, then `favicon.ico`; an empty `.none` marks a
 * site with neither.
 */
final class Favicons {
    private static final int MOST = 1 << 20, HOPS = 10;
    private static final ExecutorService fetches = Executors.newFixedThreadPool(4);
    private static final Set<String> under = ConcurrentHashMap.newKeySet();

    /** Set when a fetch failed for want of a network, which says nothing about the site. */
    private static final class Reach {
        boolean lost;
    }

    /** `dir`, then a site per line. Each is told of once its file is there. */
    static void fetch(String text) {
        String[] lines = text.split("\n");
        File dir = new File(lines[0]);
        if (!dir.isDirectory() && !dir.mkdirs()) return;
        for (int i = 1; i < lines.length; i++) {
            String site = lines[i];
            if (!under.add(site)) continue;
            fetches.execute(() -> {
                try {
                    one(dir, site);
                } finally {
                    under.remove(site);
                    Platform.tell(Platform.IN_FAVICONS, site);
                }
            });
        }
    }

    private static void one(File dir, String site) {
        for (String kind : new String[] {".png", ".ico", ".none"})
            if (new File(dir, site + kind).exists()) return;
        Reach reach = new Reach();
        byte[] png = get("https://" + site + "/apple-touch-icon.png", reach);
        if (png != null && png.length > 4 && png[1] == 'P' && png[2] == 'N' && png[3] == 'G') {
            write(dir, site + ".png", png);
            return;
        }
        byte[] ico = get("https://" + site + "/favicon.ico", reach);
        if (ico != null) write(dir, site + ".ico", ico);
        else if (!reach.lost) write(dir, site + ".none", new byte[0]);
    }

    /** Under a temporary name first, so half a file is never read. */
    private static void write(File dir, String name, byte[] data) {
        File temp = new File(dir, name + ".tmp");
        try (FileOutputStream out = new FileOutputStream(temp)) {
            out.write(data);
        } catch (IOException e) {
            temp.delete();
            return;
        }
        if (!temp.renameTo(new File(dir, name))) temp.delete();
    }

    /** The body of a 2xx answer, after redirects to https only; else null. */
    private static byte[] get(String address, Reach reach) {
        long until = System.nanoTime() + 8_000_000_000L;
        try {
            URL at = new URL(address);
            for (int hop = 0; hop <= HOPS && at.getProtocol().equals("https"); hop++) {
                long left = (until - System.nanoTime()) / 1_000_000;
                if (left <= 0) return null;
                HttpsURLConnection http = (HttpsURLConnection) at.openConnection();
                http.setInstanceFollowRedirects(false);
                http.setUseCaches(false);
                http.setConnectTimeout((int) left);
                http.setReadTimeout((int) left);
                // Says nothing of the phone.
                http.setRequestProperty("User-Agent", "curl/8");
                http.setRequestProperty("Accept", "*/*");
                try {
                    int status = http.getResponseCode();
                    if (status >= 300 && status < 400) {
                        String next = http.getHeaderField("Location");
                        if (next == null) return null;
                        at = new URL(at, next);
                        continue;
                    }
                    if (status < 200 || status >= 300 || http.getContentLengthLong() > MOST) return null;
                    ByteArrayOutputStream got = new ByteArrayOutputStream();
                    try (InputStream in = http.getInputStream()) {
                        byte[] chunk = new byte[16384];
                        for (int n; (n = in.read(chunk)) > 0;) {
                            got.write(chunk, 0, n);
                            if (got.size() > MOST || System.nanoTime() > until) return null;
                        }
                    }
                    return got.toByteArray();
                } finally {
                    http.disconnect();
                }
            }
        } catch (UnknownHostException | ConnectException | NoRouteToHostException e) {
            reach.lost = true;
        } catch (IOException | RuntimeException e) {
            Log.i(Platform.TAG, "no favicon at " + address);
        }
        return null;
    }
}
