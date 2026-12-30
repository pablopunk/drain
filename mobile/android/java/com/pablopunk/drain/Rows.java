package com.pablopunk.drain;

import android.content.Context;
import android.content.res.ColorStateList;
import android.graphics.Color;
import android.graphics.drawable.ColorDrawable;
import android.graphics.drawable.RippleDrawable;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewConfiguration;
import android.view.ViewGroup;

/**
 * The list's content, as tall as all its mails, with Blood's surface kept to the part on screen as
 * it scrolls, so that the platform's scroller owns the physics, the stretch included. A held row
 * ripples.
 */
final class Rows extends ViewGroup {
    private final View surface, ripple;
    private int tall, viewport;
    private float rowPx = 1;
    private int count;
    private float downX, downY;
    private final Runnable press;

    Rows(Context context, View surface, int ink) {
        super(context);
        this.surface = surface;
        addView(surface);
        ripple = new View(context);
        ripple.setBackground(new RippleDrawable(ColorStateList.valueOf((ink & 0xffffff) | 0x1f000000), null,
                new ColorDrawable(Color.WHITE)));
        ripple.setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
        addView(ripple);
        press = () -> light(downX, downY);
    }

    void ink(int ink) {
        ((RippleDrawable) ripple.getBackground()).setColor(ColorStateList.valueOf((ink & 0xffffff) | 0x1f000000));
    }

    /** `viewport` is the scroller's height, `tall` the content's. */
    void size(int viewport, int tall, float rowPx, int count) {
        this.rowPx = Math.max(rowPx, 1);
        this.count = count;
        tall = Math.max(tall, viewport);
        if (this.viewport == viewport && this.tall == tall) return;
        this.viewport = viewport;
        this.tall = tall;
        requestLayout();
    }

    void scrolled(int y) {
        surface.setTranslationY(y);
    }

    @Override protected void onMeasure(int widthSpec, int heightSpec) {
        int width = MeasureSpec.getSize(widthSpec);
        surface.measure(MeasureSpec.makeMeasureSpec(width, MeasureSpec.EXACTLY),
                MeasureSpec.makeMeasureSpec(viewport, MeasureSpec.EXACTLY));
        ripple.measure(MeasureSpec.makeMeasureSpec(width, MeasureSpec.EXACTLY),
                MeasureSpec.makeMeasureSpec((int) rowPx, MeasureSpec.EXACTLY));
        setMeasuredDimension(width, tall);
    }

    @Override protected void onLayout(boolean changed, int l, int t, int r, int b) {
        surface.layout(0, 0, r - l, viewport);
        ripple.layout(0, 0, r - l, (int) rowPx);
    }

    private void light(float x, float y) {
        int at = (int) (y / rowPx);
        if (at < 0 || at >= count) return;
        ripple.setTranslationY(at * rowPx);
        ripple.drawableHotspotChanged(x, y - at * rowPx);
        ripple.setPressed(true);
    }

    private void drop() {
        removeCallbacks(press);
        ripple.setPressed(false);
    }

    @Override public boolean dispatchTouchEvent(MotionEvent e) {
        switch (e.getActionMasked()) {
            case MotionEvent.ACTION_DOWN:
                drop();
                downX = e.getX();
                downY = e.getY();
                postDelayed(press, ViewConfiguration.getTapTimeout());
                break;
            case MotionEvent.ACTION_MOVE:
                if (Math.hypot(e.getX() - downX, e.getY() - downY) > ViewConfiguration.get(getContext()).getScaledTouchSlop()) drop();
                break;
            case MotionEvent.ACTION_UP:
                // A tap too quick to have lit the row still ripples.
                if (Math.hypot(e.getX() - downX, e.getY() - downY) <= ViewConfiguration.get(getContext()).getScaledTouchSlop()) {
                    removeCallbacks(press);
                    light(downX, downY);
                    postDelayed(() -> ripple.setPressed(false), 80);
                } else drop();
                break;
            case MotionEvent.ACTION_CANCEL:
                drop();
                break;
            default:
                break;
        }
        return super.dispatchTouchEvent(e);
    }
}
