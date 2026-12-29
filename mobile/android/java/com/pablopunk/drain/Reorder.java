package com.pablopunk.drain;

import android.animation.ValueAnimator;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.GradientDrawable;
import android.view.HapticFeedbackConstants;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewGroup;
import androidx.core.view.ViewCompat;
import com.google.android.material.R;
import java.util.ArrayList;
import java.util.List;
import java.util.WeakHashMap;

/**
 * Holding one of a run of views, side by side in their parent, and carrying it among the others:
 * the categories' rows in the settings and their tabs over the list. The others make way, and the
 * scrolling view around them follows near its ends. TalkBack has "Move up" and "Move down".
 */
final class Reorder {
    interface Moved {
        /** Places in the run. */
        void moved(int from, int to);
    }

    private static final WeakHashMap<View, List<Integer>> ACTIONS = new WeakHashMap<>();

    private final ViewGroup parent, scroller;
    private final boolean vertical;
    /** Where in the parent the run starts, and how many it has. */
    private final int first, count;
    private final Moved moved;
    /** Runs when a view is picked up, and again once it is down. */
    private final Runnable lifted, landed;
    private View held;
    private int from, to, downScroll;
    private float down, at;
    private Drawable look;

    Reorder(ViewGroup parent, ViewGroup scroller, boolean vertical, int first, int count, Moved moved,
            Runnable lifted, Runnable landed) {
        this.parent = parent;
        this.scroller = scroller;
        this.vertical = vertical;
        this.first = first;
        this.count = count;
        this.moved = moved;
        this.lifted = lifted;
        this.landed = landed;
    }

    boolean holding() { return held != null; }

    /** A long press on `item` picks it up, and so does a touch on `handle`, if it has one. */
    void attach(View item, View handle) {
        item.setOnLongClickListener(v -> {
            lift(item);
            return true;
        });
        item.setOnTouchListener((v, e) -> touch(item, e));
        if (handle != null) {
            handle.setOnTouchListener((v, e) -> {
                if (e.getActionMasked() != MotionEvent.ACTION_DOWN) return touch(item, e);
                at = vertical ? e.getRawY() : e.getRawX();
                lift(item);
                return true;
            });
        }
        int place = parent.indexOfChild(item) - first;
        List<Integer> ids = new ArrayList<>();
        ids.add(ViewCompat.addAccessibilityAction(item, "Move up", (v, args) -> step(place, -1)));
        ids.add(ViewCompat.addAccessibilityAction(item, "Move down", (v, args) -> step(place, 1)));
        ACTIONS.put(item, ids);
    }

    /** Takes back what `attach` gave a view that is now something else's. */
    static void detach(View item) {
        item.setOnLongClickListener(null);
        item.setLongClickable(false);
        item.setOnTouchListener(null);
        List<Integer> ids = ACTIONS.remove(item);
        if (ids != null) for (int id : ids) ViewCompat.removeAccessibilityAction(item, id);
    }

    private boolean step(int place, int by) {
        if (place + by < 0 || place + by >= count) return false;
        moved.moved(place, place + by);
        return true;
    }

    private boolean touch(View item, MotionEvent e) {
        at = vertical ? e.getRawY() : e.getRawX();
        if (held != item) return false;
        switch (e.getActionMasked()) {
            case MotionEvent.ACTION_MOVE: carry(); break;
            case MotionEvent.ACTION_UP: drop(true); break;
            case MotionEvent.ACTION_CANCEL: drop(false); break;
            default: break;
        }
        return true;
    }

    private void lift(View item) {
        if (held != null) return;
        held = item;
        from = to = parent.indexOfChild(item) - first;
        down = at;
        downScroll = scrolled();
        item.setPressed(false);
        parent.requestDisallowInterceptTouchEvent(true);
        item.performHapticFeedback(HapticFeedbackConstants.LONG_PRESS);
        look = item.getBackground();
        GradientDrawable card = new GradientDrawable();
        card.setColor(Kit.color(item.getContext(), R.attr.colorSurfaceContainerHighest));
        card.setCornerRadius(Kit.dp(item.getContext(), 12));
        item.setBackground(card);
        item.setTranslationZ(Kit.dp(item.getContext(), 8));
        lifted.run();
        item.postOnAnimation(this::edge);
    }

    private View child(int place) { return parent.getChildAt(first + place); }
    private int start(View v) { return vertical ? v.getTop() : v.getLeft(); }
    private int size(View v) { return vertical ? v.getHeight() : v.getWidth(); }
    private int scrolled() { return vertical ? scroller.getScrollY() : scroller.getScrollX(); }

    private void shift(View v, float by) {
        if (vertical) v.setTranslationY(by);
        else v.setTranslationX(by);
    }

    /** How far the view at `place` stands aside while the held one is headed for `to`. */
    private int aside(int place) {
        if (place > from && place <= to) return -size(held);
        if (place < from && place >= to) return size(held);
        return 0;
    }

    /** The middle, as it now shows, of the view `position` places along with the held one at `to`. */
    private float middle(int position) {
        int other = position > to ? position - 1 : position;
        int place = other >= from ? other + 1 : other;
        return start(child(place)) + aside(place) + size(child(place)) / 2f;
    }

    private void carry() {
        float by = at - down + scrolled() - downScroll;
        View last = child(count - 1);
        by = Math.max(start(child(0)) - start(held), by);
        by = Math.min(start(last) + size(last) - start(held) - size(held), by);
        shift(held, by);
        // A place is taken once the held view's edge passes its middle: with middles against
        // middles, a wide one could never pass a narrow one at an end.
        float near = start(held) + by, far = near + size(held);
        int was = to;
        while (to + 1 < count && far > middle(to + 1)) to++;
        while (to > 0 && near < middle(to - 1)) to--;
        if (to == was) return;
        held.performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK);
        for (int i = 0; i < count; i++) {
            if (i == from) continue;
            android.view.ViewPropertyAnimator move = child(i).animate().setDuration(150);
            if (vertical) move.translationY(aside(i));
            else move.translationX(aside(i));
        }
    }

    /** Scrolls while the finger is near an end. */
    private void edge() {
        if (held == null) return;
        int[] where = new int[2];
        scroller.getLocationOnScreen(where);
        float in = at - (vertical ? where[1] : where[0]);
        int length = vertical ? scroller.getHeight() : scroller.getWidth();
        int near = Kit.dp(held.getContext(), 56);
        int speed = in < near ? (int) (in - near) / 8 : in > length - near ? (int) (in - length + near) / 8 : 0;
        if (speed != 0) {
            int before = scrolled();
            scroller.scrollBy(vertical ? 0 : speed, vertical ? speed : 0);
            if (scrolled() != before) carry();
        }
        held.postOnAnimation(this::edge);
    }

    private void drop(boolean keep) {
        View item = held;
        int was = from, now = keep ? to : from;
        float end = now > was ? start(child(now)) + size(child(now)) - size(item) - start(item)
                : now < was ? start(child(now)) - start(item) : 0;
        if (!keep) for (int i = 0; i < count; i++) if (i != was) shift(child(i), 0);
        ValueAnimator settle = ValueAnimator.ofFloat(vertical ? item.getTranslationY() : item.getTranslationX(), end);
        settle.setDuration(150);
        settle.addUpdateListener(a -> shift(item, (float) a.getAnimatedValue()));
        settle.addListener(new android.animation.AnimatorListenerAdapter() {
            @Override public void onAnimationEnd(android.animation.Animator a) {
                for (int i = 0; i < count; i++) {
                    child(i).animate().cancel();
                    shift(child(i), 0);
                }
                item.setTranslationZ(0);
                item.setBackground(look);
                held = null;
                if (now != was) moved.moved(was, now);
                landed.run();
            }
        });
        settle.start();
    }
}
