package com.pablopunk.drain;

import android.annotation.SuppressLint;
import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Color;
import android.graphics.ImageFormat;
import android.graphics.Matrix;
import android.graphics.SurfaceTexture;
import android.hardware.camera2.CameraAccessException;
import android.hardware.camera2.CameraCaptureSession;
import android.hardware.camera2.CameraCharacteristics;
import android.hardware.camera2.CameraDevice;
import android.hardware.camera2.CameraManager;
import android.hardware.camera2.CaptureRequest;
import android.media.Image;
import android.media.ImageReader;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.Looper;
import android.util.Log;
import android.util.Size;
import android.view.Gravity;
import android.view.Surface;
import android.view.TextureView;
import android.view.View;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;
import com.google.android.material.R;
import com.google.android.material.button.MaterialButton;
import com.google.android.material.progressindicator.LinearProgressIndicator;
import com.google.zxing.BarcodeFormat;
import com.google.zxing.BinaryBitmap;
import com.google.zxing.DecodeHintType;
import com.google.zxing.LuminanceSource;
import com.google.zxing.PlanarYUVLuminanceSource;
import com.google.zxing.RGBLuminanceSource;
import com.google.zxing.ReaderException;
import com.google.zxing.common.HybridBinarizer;
import com.google.zxing.ChecksumException;
import com.google.zxing.FormatException;
import com.google.zxing.multi.qrcode.QRCodeMultiReader;
import com.google.zxing.qrcode.QRCodeReader;
import java.io.File;
import java.nio.ByteBuffer;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import java.util.Map;
import org.json.JSONObject;

/**
 * The desktop's codes, read by the camera with ZXing, on the phone alone. The newest frame is read
 * as soon as the last one is done, and Blood is told of a code once while it stays.
 */
final class Scanner {
    final FrameLayout view;
    private final Context context;
    private final TextureView preview;
    private final TextView title, count, note;
    private final LinearProgressIndicator progress;
    private final MaterialButton settings;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final QRCodeReader reader = new QRCodeReader();
    private final QRCodeMultiReader careful = new QRCodeMultiReader();
    private static final Map<DecodeHintType, Object> HINTS =
            Collections.singletonMap(DecodeHintType.POSSIBLE_FORMATS, Collections.singletonList(BarcodeFormat.QR_CODE));
    private HandlerThread thread;
    private Handler worker;
    private CameraDevice camera;
    private CameraCaptureSession session;
    private ImageReader frames;
    private Size size = new Size(1280, 720);
    private byte[] pixels = new byte[0];
    private String last = "";
    private volatile boolean open;
    private long started;
    private int got;

    Scanner(Context context, Runnable close, Runnable allow) {
        this.context = context;
        view = new FrameLayout(context);
        view.setBackgroundColor(Color.BLACK);
        view.setClickable(true);
        preview = new TextureView(context);
        view.addView(preview);

        title = label(R.style.TextAppearance_Material3_TitleMedium);
        title.setText("Point at the codes on your computer");
        count = label(R.style.TextAppearance_Material3_BodyLarge);
        note = label(R.style.TextAppearance_Material3_BodyMedium);
        note.setTextColor(0xffffb74d);
        progress = new LinearProgressIndicator(context);
        progress.setTrackColor(0x55ffffff);
        progress.setIndicatorColor(0xffff5965);
        progress.setVisibility(View.INVISIBLE);
        settings = new MaterialButton(context);
        settings.setText("Open Settings");
        settings.setVisibility(View.GONE);
        settings.setOnClickListener(v -> allow.run());
        MaterialButton done = new MaterialButton(context, null, R.attr.borderlessButtonStyle);
        done.setText("Close");
        done.setTextColor(Color.WHITE);
        done.setOnClickListener(v -> close.run());

        int gap = Kit.dp(context, 24);
        FrameLayout.LayoutParams top = Kit.at(Kit.MATCH, Kit.WRAP, Gravity.TOP);
        top.setMargins(gap, gap, gap, 0);
        view.addView(title, top);
        LinearLayout bottom = Kit.column(context);
        bottom.setGravity(Gravity.CENTER_HORIZONTAL);
        for (View part : new View[] {progress, count, note}) bottom.addView(part, Kit.row(Kit.MATCH, Kit.WRAP));
        bottom.addView(settings, Kit.row(Kit.WRAP, Kit.WRAP));
        bottom.addView(done, Kit.row(Kit.WRAP, Kit.WRAP));
        FrameLayout.LayoutParams foot = Kit.at(Kit.MATCH, Kit.WRAP, Gravity.BOTTOM);
        foot.setMargins(gap, 0, gap, gap);
        view.addView(bottom, foot);
        view.setKeepScreenOn(true);
    }

    private TextView label(int appearance) {
        TextView out = Kit.text(context, appearance, R.attr.colorOnSurface);
        out.setTextColor(Color.WHITE);
        out.setGravity(Gravity.CENTER);
        out.setShadowLayer(6, 0, 0, Color.BLACK);
        return out;
    }

    void denied() {
        title.setText("drain can't use the camera");
        count.setText("Allow it in Settings to scan your computer's codes.");
        settings.setVisibility(View.VISIBLE);
    }

    void state(JSONObject state) {
        int now = state.optInt("got"), total = state.optInt("total");
        if (total > 0) {
            if (now > got) Log.i(Platform.TAG, "scan " + now + " of " + total + " at "
                    + (System.nanoTime() - started) / 1_000_000 + " ms");
            got = now;
            progress.setVisibility(View.VISIBLE);
            progress.setMax(total);
            progress.setProgressCompat(now, true);
            count.setText(now + " of " + total);
        }
        note.setText(state.optString("note").replace("this iPhone", "this phone"));
    }

    private void found(String text) {
        if (!open || text.length() > 1000 || text.equals(last)) return;
        last = text;
        // Never logged: a code's words are the sign-ins.
        Platform.tell(Platform.IN_SCANNED, text);
    }

    boolean isOpen() {
        return open;
    }

    private void start() {
        open = true;
        started = System.nanoTime();
        thread = new HandlerThread("scanner");
        thread.start();
        worker = new Handler(thread.getLooper());
    }

    void stop() {
        open = false;
        if (session != null) session.close();
        if (camera != null) camera.close();
        session = null;
        camera = null;
        if (thread != null) thread.quitSafely();
        thread = null;
    }

    // ---- the camera ----

    @SuppressLint("MissingPermission")
    void camera() {
        if (open) return;
        start();
        settings.setVisibility(View.GONE);
        CameraManager all = context.getSystemService(CameraManager.class);
        try {
            String chosen = null;
            for (String id : all.getCameraIdList()) {
                Integer facing = all.getCameraCharacteristics(id).get(CameraCharacteristics.LENS_FACING);
                if (chosen == null || facing != null && facing == CameraCharacteristics.LENS_FACING_BACK) chosen = id;
                if (facing != null && facing == CameraCharacteristics.LENS_FACING_BACK) break;
            }
            if (chosen == null) {
                title.setText("No camera to scan with");
                return;
            }
            // The size nearest 720p's pixels in its shape.
            Size[] sizes = all.getCameraCharacteristics(chosen)
                    .get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP).getOutputSizes(ImageFormat.YUV_420_888);
            long best = Long.MAX_VALUE;
            for (Size s : sizes) {
                long off = Math.abs((long) s.getWidth() * s.getHeight() - 1280L * 720)
                        + Math.abs(s.getWidth() * 9L - s.getHeight() * 16L) * 100;
                if (off < best) {
                    best = off;
                    size = s;
                }
            }
            frames = ImageReader.newInstance(size.getWidth(), size.getHeight(), ImageFormat.YUV_420_888, 3);
            frames.setOnImageAvailableListener(this::read, worker);
            all.openCamera(chosen, new CameraDevice.StateCallback() {
                @Override public void onOpened(CameraDevice device) {
                    if (!open) {
                        device.close();
                        return;
                    }
                    camera = device;
                    whenShowing();
                }
                @Override public void onDisconnected(CameraDevice device) { device.close(); }
                @Override public void onError(CameraDevice device, int error) {
                    device.close();
                    title.setText("The camera stopped");
                }
            }, main);
        } catch (CameraAccessException | RuntimeException e) {
            Log.e(Platform.TAG, "camera: " + e.getClass().getSimpleName());
            title.setText("No camera to scan with");
        }
    }

    private void whenShowing() {
        if (preview.isAvailable()) {
            stream();
            return;
        }
        preview.setSurfaceTextureListener(new TextureView.SurfaceTextureListener() {
            @Override public void onSurfaceTextureAvailable(SurfaceTexture t, int w, int h) { stream(); }
            @Override public void onSurfaceTextureSizeChanged(SurfaceTexture t, int w, int h) { fill(); }
            @Override public boolean onSurfaceTextureDestroyed(SurfaceTexture t) { return true; }
            @Override public void onSurfaceTextureUpdated(SurfaceTexture t) {}
        });
    }

    /** The preview fills the screen, cropped, not stretched. The screen is held upright meanwhile. */
    private void fill() {
        float w = preview.getWidth(), h = preview.getHeight();
        if (w == 0 || h == 0) return;
        float wide = size.getHeight(), tall = size.getWidth();
        float scale = Math.max(w / wide, h / tall);
        Matrix m = new Matrix();
        m.setScale(wide * scale / w, tall * scale / h, w / 2, h / 2);
        preview.setTransform(m);
    }

    private void stream() {
        if (camera == null || !open) return;
        fill();
        SurfaceTexture texture = preview.getSurfaceTexture();
        texture.setDefaultBufferSize(size.getWidth(), size.getHeight());
        Surface shown = new Surface(texture);
        try {
            CaptureRequest.Builder request = camera.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW);
            request.addTarget(shown);
            request.addTarget(frames.getSurface());
            request.set(CaptureRequest.CONTROL_AF_MODE, CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_PICTURE);
            camera.createCaptureSession(Arrays.asList(shown, frames.getSurface()), new CameraCaptureSession.StateCallback() {
                @Override public void onConfigured(CameraCaptureSession made) {
                    if (!open) return;
                    session = made;
                    try {
                        made.setRepeatingRequest(request.build(), null, main);
                    } catch (CameraAccessException | IllegalStateException e) {
                        Log.e(Platform.TAG, "camera: " + e.getClass().getSimpleName());
                    }
                }
                @Override public void onConfigureFailed(CameraCaptureSession failed) {
                    title.setText("The camera stopped");
                }
            }, main);
        } catch (CameraAccessException | IllegalStateException e) {
            Log.e(Platform.TAG, "camera: " + e.getClass().getSimpleName());
        }
    }

    private int seen;

    private void read(ImageReader from) {
        try (Image image = from.acquireLatestImage()) {
            if (image == null || !open) return;
            if (seen++ == 0) Log.i(Platform.TAG, "camera frames " + image.getWidth() + "x" + image.getHeight()
                    + " after " + (System.nanoTime() - started) / 1_000_000 + " ms");
            Image.Plane y = image.getPlanes()[0];
            ByteBuffer data = y.getBuffer();
            int stride = y.getRowStride(), w = image.getWidth(), h = image.getHeight();
            if (pixels.length < stride * h) pixels = new byte[stride * h];
            data.get(pixels, 0, Math.min(data.remaining(), pixels.length));
            decode(new PlanarYUVLuminanceSource(pixels, stride, h, 0, 0, w, h, false));
        } catch (IllegalStateException e) {
            // Closed under way.
        }
    }

    private void decode(LuminanceSource source) {
        BinaryBitmap picture = new BinaryBitmap(new HybridBinarizer(source));
        try {
            String text;
            try {
                text = reader.decode(picture, HINTS).getText();
            } catch (FormatException | ChecksumException e) {
                // Data that looks like a corner marker misleads the quick search: try every three.
                text = careful.decodeMultiple(picture, HINTS)[0].getText();
            }
            String read = text;
            main.post(() -> found(read));
        } catch (ReaderException e) {
            // No code in this one.
        }
    }

    // ---- a debug build's pictures, in the camera's place ----

    /** PNGs of codes and text files with a code's words on each line, shown in turn. */
    void feed(File dir) {
        start();
        worker.post(() -> {
            List<Object> all = new ArrayList<>();
            File[] files = dir.listFiles();
            if (files == null) return;
            Arrays.sort(files);
            for (File file : files) {
                if (file.getName().endsWith(".png")) {
                    Bitmap bitmap = BitmapFactory.decodeFile(file.getPath());
                    if (bitmap != null) all.add(bitmap);
                } else if (file.getName().endsWith(".txt")) {
                    try {
                        all.addAll(java.nio.file.Files.readAllLines(file.toPath()));
                    } catch (java.io.IOException e) {
                        Log.e(Platform.TAG, "scan feed: " + e.getClass().getSimpleName());
                    }
                }
            }
            if (!all.isEmpty()) main.post(() -> show(all, 0));
        });
    }

    /** As often as the desktop changes its code. */
    private void show(List<Object> all, int at) {
        if (!open) return;
        Object next = all.get(at % all.size());
        if (next instanceof Bitmap) {
            Bitmap bitmap = (Bitmap) next;
            worker.post(() -> {
                int w = bitmap.getWidth(), h = bitmap.getHeight();
                int[] argb = new int[w * h];
                bitmap.getPixels(argb, 0, w, 0, 0, w, h);
                decode(new RGBLuminanceSource(w, h, argb));
            });
        } else if (!((String) next).isEmpty()) {
            found((String) next);
        }
        main.postDelayed(() -> show(all, at + 1), 300);
    }
}
