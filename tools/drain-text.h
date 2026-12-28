/* Where the text of the picture is, so that drain can select and copy it. Run by drain in its
 * own script world after LINKS, by both readers. */
#ifndef DRAIN_TEXT_H
#define DRAIN_TEXT_H

/* The most bytes of the lines before the picture. drain refuses more. */
#define DT_MAX_HEADER 3000000

/* An expression, run first: a mail made wider than the page is made smaller until it fits, as far
 * as its words stay readable. Addresses and the like are broken first; other words never are.
 * Older WebKits (macOS 15's) give the rectangles of what is made smaller as if it were not:
 * `drainScale` is what to multiply them by. */
static const char *const DT_FIT =
"(function () { globalThis.drainScale = 1; try {\n"
"  var root = Object.getOwnPropertyDescriptor(Document.prototype, 'documentElement').get.call(document);\n"
"  var body = Document.prototype.querySelector.call(document, 'body');\n"
"  var wide = Object.getOwnPropertyDescriptor(Element.prototype, 'scrollWidth').get;\n"
"  var up = Object.getOwnPropertyDescriptor(Node.prototype, 'parentElement').get;\n"
"  for (var i = 0, zoom = 1; body && i < 3; i++) {\n"
"    var w = Math.max(wide.call(root), wide.call(body) * (i ? zoom : 1));\n"
"    if (w > 682 && i === 0) {\n"
"      var walk = Document.prototype.createTreeWalker.call(document, body, NodeFilter.SHOW_TEXT);\n"
"      for (var t = walk.nextNode(); t; t = walk.nextNode()) if (/\\S{40}/.test(t.data)) up.call(t).style.setProperty('overflow-wrap', 'anywhere', 'important');\n"
"      w = Math.max(wide.call(root), wide.call(body));\n"
"    }\n"
"    if (w <= 682 || w > 1700) break;\n"
"    zoom = Math.max(0.4, zoom * 680 / w);\n"
"    body.style.setProperty('zoom', zoom, 'important');\n"
"  }\n"
"  if (zoom < 1) {\n"
"    var probe = Document.prototype.createElement.call(document, 'div');\n"
"    probe.style.cssText = 'all:initial !important;display:block !important;position:absolute !important;top:0 !important;left:0 !important;width:100px !important;height:1px !important;zoom:0.5 !important';\n"
"    Node.prototype.appendChild.call(root, probe);\n"
"    if (Element.prototype.getBoundingClientRect.call(probe).width > 75) globalThis.drainScale = zoom;\n"
"    Node.prototype.removeChild.call(root, probe);\n"
"  }\n"
"} catch (x) {} return ''; })()";

/* An expression: `text BREAK X Y H D,D,... CHARACTERS` lines in document order, one for each
 * stretch of text on one line of the page, or nothing. BREAK is 1 when a new paragraph, cell or
 * line starts there and 0 when the text only wrapped. Each D is how far right the next character
 * begins (left, if negative), so there are as many as characters. */
static const char *const DT_TEXT =
"(function () { try {\n"
"  var parent = Object.getOwnPropertyDescriptor(Node.prototype, 'parentElement').get;\n"
"  var walk = Document.prototype.createTreeWalker.call(document, document, NodeFilter.SHOW_TEXT | NodeFilter.SHOW_ELEMENT);\n"
"  var range = Document.prototype.createRange.call(document);\n"
"  var until = Date.now() + 3000, out = [], size = 0, count = 0, run = null, block = null, broken = true, space = false;\n"
"  var flush = function () {\n"
"    if (!run) return;\n"
"    var d = [], at = Math.round(run.at[0]);\n"
"    for (var i = 1; i < run.at.length; i++) { var to = Math.round(run.at[i]); d.push(to - at); at = to; }\n"
"    var y = Math.max(0, Math.floor(run.top)), x = Math.round(run.at[0]), h = Math.min(16000, Math.ceil(run.bottom)) - y;\n"
"    var inside = run.at.every(function (v) { return v > -0.5 && v < 680.5; });\n"
"    if (inside && h > 2 && run.text.trim()) {\n"
"      var line = 'text ' + (run.broken ? 1 : 0) + ' ' + x + ' ' + y + ' ' + h + ' ' + d.join(',') + ' ' + run.text + '\\n';\n"
"      out.push(line); size += line.length;\n"
"    } else if (run.broken) broken = true;\n"
"    run = null;\n"
"  };\n"
"  for (var node = walk.nextNode(); node && size < 400000 && count < 100000 && Date.now() < until; node = walk.nextNode()) {\n"
"    if (node.nodeType !== 3) { if (node instanceof HTMLBRElement) { flush(); broken = true; } continue; }\n"
"    range.selectNodeContents(node);\n"
"    if (!range.getClientRects().length) { if (/\\s/.test(node.data)) space = true; continue; }\n"
"    var up = parent.call(node), own = up && getComputedStyle(up);\n"
"    if (!own || own.visibility !== 'visible') continue;\n"
"    var keeps = /^(pre|break-spaces)/.test(own.whiteSpace), hidden = false, found = null;\n"
"    for (var e = up, deep = 0; e && deep < 300; deep++, e = parent.call(e)) {\n"
"      var s = getComputedStyle(e);\n"
"      if (+s.opacity === 0 || (s.overflowY === 'hidden' && s.display !== 'inline' && Element.prototype.getBoundingClientRect.call(e).height < 2)) { hidden = true; break; }\n"
"      if (!found && !/^(inline|contents|ruby)/.test(s.display)) found = e;\n"
"    }\n"
"    if (hidden) continue;\n"
"    if (found !== block) { flush(); block = found; broken = true; }\n"
"    var data = node.data, rtl = own.direction === 'rtl' || /[\\u0590-\\u08ff]/.test(data);\n"
"    for (var i = 0; i < data.length && count < 100000; ) {\n"
"      var c = String.fromCodePoint(data.codePointAt(i)), from = i;\n"
"      i += c.length; count++;\n"
"      if (count % 1000 === 0 && Date.now() > until) break;\n"
"      if (c === '\\n' && keeps) { flush(); broken = true; continue; }\n"
"      if (/[\\u0000-\\u0008\\u000e-\\u001f\\u007f-\\u009f\\u00ad\\u034f\\u061c\\u200b\\u200e\\u200f\\u2028-\\u202e\\u2060-\\u2069\\ufeff]|[\\ud800-\\udfff]$/.test(c) && c.length === 1) continue;\n"
"      var blank = /\\s/.test(c);\n"
"      range.setStart(node, from); range.setEnd(node, i);\n"
"      var rects = range.getClientRects(), r = null;\n"
"      for (var k = 0; k < rects.length && !r; k++) if (rects[k].width > 0) r = rects[k];\n"
"      if (r && drainScale !== 1) r = { top: r.top * drainScale, bottom: r.bottom * drainScale, left: r.left * drainScale, right: r.right * drainScale };\n"
"      if (!r) {\n"
"        if (blank) space = true;\n"
"        else if (run) { run.text += c; run.at.push(run.at[run.at.length - 1]); }\n"
"        continue;\n"
"      }\n"
"      if (r.top >= 16000) break;\n"
"      var right = false;\n"
"      if (rtl) {\n"
"        if (run && run.text.length) right = Math.abs(r.right - run.at[run.at.length - 1]) < 1.5 && Math.abs(r.left - run.at[run.at.length - 1]) >= 1.5;\n"
"        else right = /[\\u0590-\\u08ff]/.test(c);\n"
"      }\n"
"      var start = right ? r.right : r.left, end = right ? r.left : r.right;\n"
"      if (run && (Math.abs(r.bottom - run.bottom) > 3 || Math.abs(r.top - run.top) > 3 || Math.abs(start - run.at[run.at.length - 1]) > 1.5)) {\n"
"        if (space && !/ $/.test(run.text)) { run.text += ' '; run.at.push(run.at[run.at.length - 1]); }\n"
"        flush();\n"
"        if (rtl) { right = /[\\u0590-\\u08ff]/.test(c); start = right ? r.right : r.left; end = right ? r.left : r.right; }\n"
"      }\n"
"      if (!run) { run = { broken: broken, top: r.top, bottom: r.bottom, at: [start], text: '' }; broken = false; }\n"
"      space = false;\n"
"      run.text += blank ? ' ' : c;\n"
"      run.at.push(end);\n"
"    }\n"
"  }\n"
"  flush();\n"
"  return out.join('');\n"
"} catch (x) { return ''; } })()";

#endif
