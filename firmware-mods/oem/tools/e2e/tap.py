# Reads a uiautomator dump on stdin, prints the center "x y" of the node whose text/content-desc contains argv[1].
import sys, re
s = sys.stdin.read()
for m in re.finditer(r'<node [^>]*>', s):
    n = m.group(0)
    t = re.search(r'(?:text|content-desc)="([^"]*)"', n)
    if t and sys.argv[1] in t.group(1):
        x1, y1, x2, y2 = map(int, re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', n).groups())
        print((x1 + x2) // 2, (y1 + y2) // 2); break
