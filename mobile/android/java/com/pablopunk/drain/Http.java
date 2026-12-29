package com.pablopunk.drain;

import android.util.Log;
import java.io.ByteArrayOutputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.ConnectException;
import java.net.SocketTimeoutException;
import java.net.URL;
import java.net.UnknownHostException;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicInteger;
import javax.net.ssl.HttpsURLConnection;
import javax.net.ssl.SSLException;
import org.json.JSONArray;
import org.json.JSONObject;

/**
 * A `drain.curl.Request` as JSON over HttpsURLConnection. The output is what `curl` would print,
 * and the exit codes are `curl`'s. Only each request's host, path and status are logged.
 */
final class Http {
    private static final int MOST = 1 << 25;
    private static final ExecutorService single = Executors.newCachedThreadPool();
    private static final ExecutorService many = Executors.newFixedThreadPool(8);

    static {
        System.setProperty("http.maxConnections", "8");
    }

    private static final class Reply {
        int exit, status;
        byte[] body = new byte[0];
    }

    static void run(Platform.Job job, String text) {
        try {
            JSONObject r = new JSONObject(text);
            JSONArray urls = r.getJSONArray("urls");
            String token = r.optString("token");
            String body = r.isNull("body") ? null : r.getString("body");
            boolean json = r.optBoolean("json");
            int seconds = r.optInt("seconds", 60);
            String dir = r.optString("dir");
            if (dir.isEmpty()) {
                if (urls.length() != 1) {
                    job.done(1, null);
                    return;
                }
                String url = urls.getString(0);
                single.execute(() -> {
                    Reply got = fetch(job, url, token, body, json, seconds, 0);
                    if (got.exit != 0) {
                        job.done(got.exit, null);
                        return;
                    }
                    ByteArrayOutputStream out = new ByteArrayOutputStream();
                    out.write(got.body, 0, got.body.length);
                    byte[] line = ("\n" + got.status).getBytes(StandardCharsets.UTF_8);
                    out.write(line, 0, line.length);
                    job.done(0, out.toByteArray());
                });
                return;
            }
            if (urls.length() == 0) {
                job.done(0, null);
                return;
            }
            AtomicInteger left = new AtomicInteger(urls.length()), worst = new AtomicInteger();
            for (int i = 0; i < urls.length(); i++) {
                String url = urls.getString(i), file = dir + "/" + i + ".json";
                many.execute(() -> {
                    Reply got = fetch(job, url, token, null, false, seconds, 3);
                    if (got.exit != 0) worst.set(got.exit);
                    else {
                        try (FileOutputStream out = new FileOutputStream(file)) {
                            out.write(got.body);
                        } catch (IOException e) {
                            worst.set(23);
                        }
                    }
                    if (left.decrementAndGet() == 0) job.done(worst.get(), null);
                });
            }
        } catch (org.json.JSONException e) {
            job.done(1, null);
        }
    }

    /** One call, retried up to `tries` more times when the server asks to slow down. */
    private static Reply fetch(Platform.Job job, String url, String token, String body, boolean json,
            int seconds, int tries) {
        Reply reply = new Reply();
        String where = "";
        try {
            URL at = new URL(url);
            where = at.getHost() + at.getPath();
            byte[] made = Testing.reply(at, token, body);
            if (made != null) {
                reply.status = 200;
                reply.body = made;
                return reply;
            }
            if (!at.getProtocol().equals("https")) {
                reply.exit = 1;
                return reply;
            }
            while (!job.dropped) {
                HttpsURLConnection http = (HttpsURLConnection) at.openConnection();
                // A redirect is an answer, as it is to `curl`: the token goes nowhere else.
                http.setInstanceFollowRedirects(false);
                http.setUseCaches(false);
                http.setConnectTimeout(15000);
                http.setReadTimeout(seconds * 1000);
                if (!token.isEmpty()) http.setRequestProperty("Authorization", "Bearer " + token);
                if (body != null) {
                    http.setDoOutput(true);
                    http.setRequestProperty("Content-Type",
                            json ? "application/json" : "application/x-www-form-urlencoded");
                    try (OutputStream out = http.getOutputStream()) {
                        out.write(body.getBytes(StandardCharsets.UTF_8));
                    }
                }
                int status = http.getResponseCode();
                if (tries > 0 && (status == 408 || status == 429 || status >= 500 && status <= 504)) {
                    long asked = http.getHeaderFieldInt("Retry-After", 0);
                    Thread.sleep(1000 * (asked > 0 ? Math.min(asked, 60) : 1L << (3 - tries)));
                    tries--;
                    continue;
                }
                ByteArrayOutputStream got = new ByteArrayOutputStream();
                long until = System.nanoTime() + seconds * 1_000_000_000L;
                try (InputStream in = status < 400 ? http.getInputStream() : http.getErrorStream()) {
                    byte[] chunk = new byte[16384];
                    for (int n; in != null && (n = in.read(chunk)) > 0;) {
                        got.write(chunk, 0, n);
                        if (got.size() > MOST || System.nanoTime() > until || job.dropped) throw new SocketTimeoutException();
                    }
                }
                Log.i(Platform.TAG, "http " + where + " " + status);
                reply.status = status;
                reply.body = got.toByteArray();
                return reply;
            }
            reply.exit = 28;
        } catch (UnknownHostException e) {
            reply.exit = 6;
        } catch (ConnectException e) {
            reply.exit = 7;
        } catch (SocketTimeoutException e) {
            reply.exit = 28;
        } catch (SSLException e) {
            reply.exit = 60;
        } catch (IOException | InterruptedException | RuntimeException e) {
            reply.exit = 1;
        }
        Log.i(Platform.TAG, "http " + where + " exit " + reply.exit);
        return reply;
    }
}
