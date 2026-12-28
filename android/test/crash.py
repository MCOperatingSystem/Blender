"""Names the functions in Blender's crash log.   crash.py functions.txt.gz < log"""
import bisect
import gzip
import re
import sys

log = sys.stdin.read().splitlines()
if not log:
    sys.exit()
addresses, names = [], []
with gzip.open(sys.argv[1], "rt", errors="replace") as file:
    for line in file:
        address, _, name = line.rstrip("\n").split(" ", 2)
        addresses.append(int(address, 16))
        names.append(name)
print("--- crash, the newest call first")
for line in log:
    line = line[line.index("crash"):]
    m = re.search(r"libblender\.so \+0x([0-9a-f]+)", line)
    at = bisect.bisect_right(addresses, int(m[1], 16)) - 1 if m else -1
    print(line, names[at][:200] if at >= 0 else "")
