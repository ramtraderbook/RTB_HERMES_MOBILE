"""Print key.properties storeFile the way java.util.Properties.load does.

InputStream decoding is ISO-8859-1. The last storeFile wins. Escapes such as
\\\\ become \\. Prints that value and nothing else. Exit 2 when it is missing
or blank. Does not print any other property.
"""
import sys
from pathlib import Path


def logical_lines(text):
    physical = text.splitlines()
    # splitlines drops a trailing break; a continuation still ends on the last
    # physical line, which matches Properties when the file ends mid-escape.
    lines = []
    buf = ""
    cont = False
    for phys in physical:
        if cont:
            phys = phys.lstrip(" \t\f")
            buf += phys
        else:
            buf = phys
        slashes = 0
        for ch in reversed(buf):
            if ch != "\\":
                break
            slashes += 1
        if slashes % 2 == 1:
            buf = buf[:-1]
            cont = True
        else:
            lines.append(buf)
            buf = ""
            cont = False
    if cont:
        lines.append(buf)
    return lines


def unescape(value):
    out = []
    i = 0
    n = len(value)
    while i < n:
        if value[i] != "\\":
            out.append(value[i])
            i += 1
            continue
        i += 1
        if i >= n:
            break
        c = value[i]
        i += 1
        if c == "u":
            hexv = value[i:i + 4]
            if len(hexv) != 4 or any(ch not in "0123456789abcdefABCDEF" for ch in hexv):
                raise ValueError("bad unicode escape")
            out.append(chr(int(hexv, 16)))
            i += 4
        elif c == "t":
            out.append("\t")
        elif c == "r":
            out.append("\r")
        elif c == "n":
            out.append("\n")
        elif c == "f":
            out.append("\f")
        else:
            out.append(c)
    return "".join(out)


def parse_entry(line):
    i = 0
    n = len(line)
    while i < n and line[i] in " \t\f":
        i += 1
    if i >= n or line[i] in "#!":
        return None
    key_start = i
    preceding = False
    sep = n
    has_sep = False
    while i < n:
        c = line[i]
        if c in "=:" and not preceding:
            sep = i
            has_sep = True
            break
        if c in " \t\f" and not preceding:
            sep = i
            break
        preceding = c == "\\" and not preceding
        i += 1
    value_start = sep + 1 if sep < n else n
    while value_start < n:
        c = line[value_start]
        if c in " \t\f":
            value_start += 1
            continue
        if not has_sep and c in "=:":
            has_sep = True
            value_start += 1
            continue
        break
    return unescape(line[key_start:sep]), unescape(line[value_start:])


def load_properties(text):
    props = {}
    for line in logical_lines(text):
        item = parse_entry(line)
        if item is None:
            continue
        key, value = item
        props[key] = value
    return props


def store_file(text):
    value = load_properties(text).get("storeFile")
    if value is None or value.strip() == "":
        return None
    return value


def main(argv=None):
    argv = sys.argv if argv is None else argv
    if len(argv) != 2:
        print("usage: storefile_properties.py <key.properties>", file=sys.stderr)
        return 2
    try:
        raw = Path(argv[1]).read_bytes().decode("latin-1")
        value = store_file(raw)
    except (OSError, ValueError):
        print("storeFile: properties file could not be read", file=sys.stderr)
        return 2
    if value is None:
        return 2
    sys.stdout.write(value + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
