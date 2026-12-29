#!/usr/bin/env python3
"""Blood's iOS view sends every drag the app claims as moves. drain claims a press on a row, so
that a sideways drag swipes it; this makes one that starts up or down scroll, as Android's view does."""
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
# A scroll ends without a word, and pulling to refresh acts when it does (1008, `loop.blood`).
replace("    else [self syncKeyboard:NO];\n",
        "    else {\n        [self send:1008 mods:0 a:0 b:0 text:nil];\n        [self syncKeyboard:NO];\n    }\n")
replace("    _dragging = _controlDrag = NO;\n", "    _dragging = _controlDrag = _decided = NO;\n")
open(path, "w").write(source)
