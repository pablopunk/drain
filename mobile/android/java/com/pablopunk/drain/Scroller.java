package com.pablopunk.drain;

import android.content.Context;
import android.graphics.Rect;
import android.view.MotionEvent;
import android.view.ViewConfiguration;
import android.widget.ScrollView;

/**
 * The platform's scroll view, which leaves a drag that starts sideways to the row under it: it may
 * then go up and down to take more rows.
 */
final class Scroller extends ScrollView {
    private float downX, downY;
    private boolean decided, sideways;
    Runnable moved = () -> {};

    Scroller(Context context) {
        super(context);
        setFillViewport(false);
        setVerticalScrollBarEnabled(true);
    }

    /** Whether this touch is a swipe along a row. */
    boolean sideways(MotionEvent e) {
        track(e);
        return sideways;
    }

    private void track(MotionEvent e) {
        if (e.getActionMasked() == MotionEvent.ACTION_DOWN) {
            downX = e.getX();
            downY = e.getY();
            decided = sideways = false;
        } else if (!decided && e.getActionMasked() == MotionEvent.ACTION_MOVE) {
            float dx = e.getX() - downX, dy = e.getY() - downY;
            if (Math.hypot(dx, dy) <= ViewConfiguration.get(getContext()).getScaledTouchSlop()) return;
            decided = true;
            sideways = Math.abs(dx) >= Math.abs(dy);
        }
    }

    @Override public boolean dispatchTouchEvent(MotionEvent e) {
        track(e);
        return super.dispatchTouchEvent(e);
    }

    @Override public boolean onInterceptTouchEvent(MotionEvent e) {
        if (sideways) return false;
        return super.onInterceptTouchEvent(e);
    }

    // Blood's surface takes focus, which is not a reason to scroll.
    @Override protected int computeScrollDeltaToGetChildRectOnScreen(Rect rect) {
        return 0;
    }

    @Override protected void onScrollChanged(int l, int t, int oldl, int oldt) {
        super.onScrollChanged(l, t, oldl, oldt);
        moved.run();
    }

    @Override protected void onSizeChanged(int w, int h, int oldw, int oldh) {
        super.onSizeChanged(w, h, oldw, oldh);
        post(moved);
    }
}
