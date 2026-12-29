package com.pablopunk.drain;

import android.content.Context;
import android.content.SharedPreferences;
import android.net.LocalServerSocket;
import android.net.LocalSocket;
import android.os.Process;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.Base64;
import android.util.Log;
import java.io.ByteArrayOutputStream;
import java.io.DataInputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.ConnectException;
import java.net.SocketTimeoutException;
import java.net.URL;
import java.net.UnknownHostException;
import java.nio.charset.StandardCharsets;
import java.security.KeyStore;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;
import javax.net.ssl.HttpsURLConnection;

/**
 * Android's side of the programs drain runs (see jni/shim.c): `curl` over HttpsURLConnection,
 * `secret-tool` over the Android Keystore and `xdg-open`. Nothing sent through here is logged but
 * the URL to open and each request's host, status and time.
 */
final class Programs {
    private static final String TAG = "drain";
    private static final String KEY_ALIAS = "drain";
    private static final ExecutorService calls = Executors.newCachedThreadPool();
    private static final ExecutorService transfers = Executors.newFixedThreadPool(8);
    private static boolean started;

    static synchronized void start(Context context) throws Exception {
        if (started) return;
        System.setProperty("http.maxConnections", "8");
        Context app = context.getApplicationContext();
        LocalServerSocket server = new LocalServerSocket("com.pablopunk.drain.programs");
        started = true;
        new Thread(() -> {
            while (true) {
                try {
                    LocalSocket socket = server.accept();
                    calls.execute(() -> serve(app, socket));
                } catch (IOException e) {
                    Log.e(TAG, "programs: accept failed", e);
                    return;
                }
            }
        }).start();
    }

    private static final class Result {
        final int code;
        final byte[] out;
        Result(int code, String out) {
            this.code = code;
            this.out = out.getBytes(StandardCharsets.UTF_8);
        }
    }

    private static String field(DataInputStream in) throws IOException {
        int n = in.readInt();
        if (n < 0 || n > 1 << 24) throw new IOException("bad length");
        byte[] b = new byte[n];
        in.readFully(b);
        return new String(b, StandardCharsets.UTF_8);
    }

    private static void serve(Context app, LocalSocket socket) {
        try (LocalSocket s = socket) {
            if (s.getPeerCredentials().getUid() != Process.myUid()) return;
            DataInputStream in = new DataInputStream(s.getInputStream());
            int count = in.readInt();
            List<String> argv = new ArrayList<>();
            for (int i = 0; i < count && i < 64; i++) argv.add(field(in));
            String stdin = field(in);
            String name = new File(argv.get(0)).getName();
            Result r;
            try {
                if (name.equals("curl")) r = curl(stdin);
                else if (name.equals("secret-tool")) r = secretTool(app, argv, stdin);
                else if (name.equals("xdg-open")) {
                    Log.i(TAG, "open in browser: " + argv.get(1));
                    r = new Result(0, "");
                } else r = new Result(127, "");
            } catch (Exception e) {
                Log.e(TAG, name + " failed: " + e.getClass().getSimpleName());
                r = new Result(1, "");
            }
            OutputStream out = s.getOutputStream();
            out.write(r.code);
            out.write(r.out);
        } catch (IOException e) {
            // The job was stopped and its program with it.
            Log.i(TAG, "programs: caller went away");
        }
    }

    // curl: the config files drain.curl writes.

    private static final class Transfer {
        String url;
        String output;
    }

    private static String unquote(String v) {
        if (v.length() < 2 || !v.startsWith("\"")) return v;
        StringBuilder b = new StringBuilder();
        for (int i = 1; i < v.length() - 1; i++) {
            char c = v.charAt(i);
            if (c == '\\' && i + 2 < v.length()) {
                c = v.charAt(++i);
                if (c == 'n') c = '\n';
                else if (c == 'r') c = '\r';
            }
            b.append(c);
        }
        return b.toString();
    }

    private static Result curl(String config) throws Exception {
        List<Transfer> list = new ArrayList<>();
        List<String> headers = new ArrayList<>();
        String form = null, raw = null;
        int seconds = 60, retry = 0;
        boolean status = false;
        for (String line : config.split("\n")) {
            int eq = line.indexOf(" = ");
            String key = eq < 0 ? line.trim() : line.substring(0, eq);
            String value = eq < 0 ? "" : unquote(line.substring(eq + 3));
            switch (key) {
                case "url": {
                    Transfer t = new Transfer();
                    t.url = value;
                    list.add(t);
                    break;
                }
                case "output": list.get(list.size() - 1).output = value; break;
                case "header": headers.add(value); break;
                case "data": form = value; break;
                case "data-raw": raw = value; break;
                case "max-time": seconds = Integer.parseInt(value); break;
                case "retry": retry = Integer.parseInt(value); break;
                case "write-out": status = true; break;
                default: break;
            }
        }
        String body = form != null ? form : raw;
        long t0 = System.nanoTime();
        final int wait = seconds, tries = retry;
        final boolean withStatus = status;
        if (list.size() == 1 && list.get(0).output == null) {
            Result r = one(list.get(0), headers, body, wait, tries, withStatus);
            URL u = new URL(list.get(0).url);
            Log.i(TAG, "https " + u.getHost() + u.getPath() + " exit " + r.code
                    + (r.code == 0 && withStatus ? " status " + lastLine(r.out) : "")
                    + " in " + (System.nanoTime() - t0) / 1000000 + " ms");
            return r;
        }
        List<Future<Result>> running = new ArrayList<>();
        for (Transfer t : list) running.add(transfers.submit(() -> one(t, headers, null, wait, tries, false)));
        int code = 0;
        for (Future<Result> f : running) {
            Result r = f.get();
            if (r.code != 0) code = r.code;
        }
        Log.i(TAG, "https " + list.size() + " in parallel, exit " + code + " in " + (System.nanoTime() - t0) / 1000000 + " ms");
        return new Result(code, "");
    }

    private static String lastLine(byte[] out) {
        String s = new String(out, StandardCharsets.UTF_8);
        return s.substring(s.lastIndexOf('\n') + 1);
    }

    private static Result one(Transfer t, List<String> headers, String body, int seconds, int retry, boolean status)
            throws Exception {
        for (int attempt = 0; ; attempt++) {
            try {
                HttpsURLConnection http = (HttpsURLConnection) new URL(t.url).openConnection();
                http.setInstanceFollowRedirects(false);
                http.setConnectTimeout(15000);
                http.setReadTimeout(seconds * 1000);
                for (String h : headers) {
                    int colon = h.indexOf(':');
                    http.setRequestProperty(h.substring(0, colon), h.substring(colon + 1).trim());
                }
                if (body != null) {
                    http.setDoOutput(true);
                    try (OutputStream out = http.getOutputStream()) {
                        out.write(body.getBytes(StandardCharsets.UTF_8));
                    }
                }
                int code = http.getResponseCode();
                if ((code == 429 || code >= 500) && attempt < retry) {
                    Thread.sleep(1000L << attempt);
                    continue;
                }
                ByteArrayOutputStream got = new ByteArrayOutputStream();
                try (InputStream in = code < 400 ? http.getInputStream() : http.getErrorStream()) {
                    byte[] chunk = new byte[16384];
                    for (int n; in != null && (n = in.read(chunk)) > 0 && got.size() < 1 << 25; ) got.write(chunk, 0, n);
                }
                if (t.output != null) {
                    try (FileOutputStream file = new FileOutputStream(t.output)) {
                        got.writeTo(file);
                    }
                    return new Result(0, "");
                }
                return new Result(0, got.toString("UTF-8") + (status ? "\n" + code : ""));
            } catch (UnknownHostException e) {
                return new Result(6, "");
            } catch (ConnectException e) {
                return new Result(7, "");
            } catch (SocketTimeoutException e) {
                return new Result(28, "");
            }
        }
    }

    // secret-tool: each secret sealed under a Keystore key.

    private static synchronized Result secretTool(Context app, List<String> argv, String stdin) throws Exception {
        String action = argv.get(1);
        String account = argv.get(argv.size() - 1);
        SharedPreferences prefs = app.getSharedPreferences("secrets", Context.MODE_PRIVATE);
        if (action.equals("clear")) {
            prefs.edit().remove("iv:" + account).remove("secret:" + account).commit();
            Log.i(TAG, "keystore: cleared " + account.split("-")[0]);
            return new Result(0, "");
        }
        KeyStore keys = KeyStore.getInstance("AndroidKeyStore");
        keys.load(null);
        if (!keys.containsAlias(KEY_ALIAS)) {
            KeyGenerator make = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore");
            make.init(new KeyGenParameterSpec.Builder(KEY_ALIAS,
                    KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .build());
            make.generateKey();
        }
        SecretKey key = (SecretKey) keys.getKey(KEY_ALIAS, null);
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        if (action.equals("store")) {
            cipher.init(Cipher.ENCRYPT_MODE, key);
            byte[] sealed = cipher.doFinal(stdin.getBytes(StandardCharsets.UTF_8));
            boolean kept = prefs.edit()
                    .putString("iv:" + account, Base64.encodeToString(cipher.getIV(), Base64.NO_WRAP))
                    .putString("secret:" + account, Base64.encodeToString(sealed, Base64.NO_WRAP))
                    .commit();
            Log.i(TAG, "keystore: sign-in stored under " + account.split("-")[0] + " (" + sealed.length + " bytes sealed)");
            return new Result(kept ? 0 : 1, "");
        }
        String sealed = prefs.getString("secret:" + account, null);
        Log.i(TAG, "keystore: lookup " + account.split("-")[0] + (sealed == null ? " found nothing" : " found a saved sign-in"));
        if (sealed == null) return new Result(1, "");
        cipher.init(Cipher.DECRYPT_MODE, key,
                new GCMParameterSpec(128, Base64.decode(prefs.getString("iv:" + account, ""), Base64.NO_WRAP)));
        return new Result(0, new String(cipher.doFinal(Base64.decode(sealed, Base64.NO_WRAP)), StandardCharsets.UTF_8));
    }
}
