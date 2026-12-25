"""Rewrites an SVG so that the pictures embedded in it as data become part of the drawing."""

import base64
import re
import subprocess
import sys
import urllib.parse
import xml.etree.ElementTree as ET

SVG = "{http://www.w3.org/2000/svg}"
HREF = ("href", "{http://www.w3.org/1999/xlink}href")
ET.register_namespace("", SVG[1:-1])


def picture(href):
    head, _, data = href.partition(",")
    if not head.startswith("data:image/svg+xml"):
        return None
    text = base64.b64decode(data) if head.endswith("base64") else urllib.parse.unquote_to_bytes(data)
    # usvg resolves styles, so classes of the same name in two pictures cannot meet.
    return ET.fromstring(subprocess.run(["usvg", "-", "-c"], input=text, stdout=subprocess.PIPE, check=True).stdout)


tree = ET.parse(sys.argv[1])
for e in tree.iter():
    # Some letters ask for the drawing's only font in lower case and in quotes, under which usvg does not find it.
    if "font-family" in e.attrib:
        e.set("font-family", "JetBrains Mono")
for n, image in enumerate(list(tree.iter(SVG + "image"))):
    href = next((image.attrib[h] for h in HREF if h in image.attrib), "")
    inner = picture(href)
    if inner is None:
        continue
    for e in inner.iter():
        for k, v in e.attrib.items():
            if k == "id":
                e.set(k, f"p{n}-{v}")
            elif k in HREF or "url(#" in v:
                e.set(k, re.sub(r"(^|url\()#", rf"\1#p{n}-", v))
    size = [inner.get("width"), inner.get("height")]
    box = {"viewBox": inner.get("viewBox") or "0 0 " + " ".join(size), "preserveAspectRatio": image.get("preserveAspectRatio", "xMidYMid meet")}
    frame = ET.Element(SVG + "svg", {k: image.attrib.pop(k) for k in ("x", "y", "width", "height") if k in image.attrib} | box)
    frame.extend(inner)
    for h in HREF + ("preserveAspectRatio",):
        image.attrib.pop(h, None)
    image.tag = SVG + "g"
    image.append(frame)
tree.write(sys.argv[1])
