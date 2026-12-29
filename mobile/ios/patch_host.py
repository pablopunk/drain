#!/usr/bin/env python3
"""Blood's iOS view sends every drag the app claims as moves. drain claims a press on a row, so
that a sideways drag swipes it; this leaves one that starts up or down alone, for UIKit to scroll, and
fits the view to living inside a scroll view."""
import sys

path = sys.argv[1]
source = open(path).read()


def replace(old, new):
    global source
    assert source.count(old) == 1, old
    source = source.replace(old, new)


replace("inFlight;\n@property(nonatomic) CGSize", "inFlight, decided;\n@property(nonatomic) CGSize")
replace("    if (_controlDrag) {\n        if (!CGPointEqualToPoint",
        "    if (_controlDrag && !_decided) {\n"
        "        CGFloat dx = p.x - _origin.x, dy = p.y - _origin.y;\n"
        "        if (hypot(dx, dy) <= 8) return;\n"
        "        _decided = YES;\n"
        "        if (fabs(dy) > fabs(dx)) _controlDrag = NO;\n"
        "    }\n"
        "    if (_controlDrag) {\n        if (!CGPointEqualToPoint")
replace("    _dragging = _controlDrag = NO;\n", "    _dragging = _controlDrag = _decided = NO;\n")
# The surface goes on running while another screen covers it, so what is done there is heard and
# the mail it asks for arrives. It only stops drawing.
replace("    [_link invalidate];\n    _link = nil;\n    if (!self.window) { [self suspend:nil]; return; }\n",
        "    if (!self.window) { _finger = nil; return; }\n    [_link invalidate];\n")
replace("    if (!s || (flags & ~known_flags) != 0uLL",
        "    if (s && !s.window) return 1;\n    if (!s || (flags & ~known_flags) != 0uLL")
# The list is scrolled by the scroll view around the surface (`App/Scroll.m`), VoiceOver included.
replace("- (BOOL)accessibilityScroll:(UIAccessibilityScrollDirection)direction {\n",
        "- (BOOL)accessibilityScroll:(UIAccessibilityScrollDirection)direction {\n"
        "    if ([self.superview isKindOfClass:UIScrollView.class]) return NO;\n")
# As often as the screen can, up to 120 Hz (with `CADisableMinimumFrameDurationOnPhone`).
replace("    _link.paused = YES;\n    [_link addToRunLoop",
        "    _link.preferredFrameRateRange = CAFrameRateRangeMake(80, 120, 120);\n"
        "    _link.paused = YES;\n    [_link addToRunLoop")
# Images, which `ui.ios` leaves out though its renderer draws them: senders' favicons.
replace('    if (nm) NSLog(@"Blood iOS: image uploads unavailable");\n', "")
replace("uint64_t blood_ui_toggle_fullscreen(uint64_t h)",
        "uint64_t blood_ui_image(uint64_t h, uint64_t image, const uint8_t *rgba, uint64_t len, uint64_t w, uint64_t tall) {\n"
        "    BloodSurface *s = surface(h);\n"
        "    if (!s || !s.renderer || image > UINT32_MAX || w > UINT32_MAX || tall > UINT32_MAX) return 0;\n"
        "    return ui_metal_upload_image(s.renderer, (uint32_t)image, rgba, len, (uint32_t)w, (uint32_t)tall);\n"
        "}\n\n"
        "uint64_t blood_ui_image_release(uint64_t h, uint64_t image) {\n"
        "    BloodSurface *s = surface(h);\n"
        "    if (!s || !s.renderer || image > UINT32_MAX) return 0;\n"
        "    ui_metal_release_image(s.renderer, (uint32_t)image);\n"
        "    return 1;\n"
        "}\n\n"
        "uint64_t blood_ui_toggle_fullscreen(uint64_t h)")
open(path, "w").write(source)
