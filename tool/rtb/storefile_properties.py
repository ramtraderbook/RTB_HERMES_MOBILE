"""Print key.properties storeFile the way java.util.Properties.load does.

InputStream decoding is ISO-8859-1. The last storeFile wins. Escapes such as
\\\\ become \\. Prints that value and nothing else. Exit 2 when it is missing
or blank. Does not print any other property.

`--outside-root SOURCE_ROOT` resolves storeFile (C:/, C:\\ and MSYS /c/ are
the same path) and exits 2 when that path is inside the checkout.
"""
import re
import sys
from pathlib import Path

_MSYS_DRIVE = re.compile(r"^/([A-Za-z])(?:/(.*))?$")
_WIN_DRIVE = re.compile(r"^[A-Za-z]:/")


def logical_lines(text):
    physical = text.splitlines()
    # splitlines drops a trailing break; a continuation still ends on the last
    # physical line, which matches Properties when the file ends mid-escape.
    lines = []
    buf = ""
    cont = False
    for phys in physical:
        if not cont and phys.lstrip(" \t\f")[:1] in "#!":
            # A comment is never continued. A trailing \ stays on this line.
            continue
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


def _kind_and_text(path):
    text = path.strip().replace("\\", "/")
    msys = _MSYS_DRIVE.fullmatch(text)
    if msys:
        rest = msys.group(2) or ""
        return "win", f"{msys.group(1).upper()}:/{rest}"
    if _WIN_DRIVE.match(text):
        return "win", text[0].upper() + text[1:]
    return "posix", text


def _collapse(kind, text):
    if kind == "win":
        drive = text[:2].upper()
        body = text[3:]
        absolute = True
    else:
        drive = ""
        absolute = text.startswith("/")
        body = text[1:] if absolute else text
    parts = []
    for part in body.split("/"):
        if part in ("", "."):
            continue
        if part == "..":
            if parts:
                parts.pop()
            continue
        parts.append(part)
    joined = "/".join(parts)
    if kind == "win":
        return f"{drive}/{joined}".lower().rstrip("/")
    if absolute:
        return ("/" + joined).rstrip("/") or "/"
    return joined


def is_absolute_store(value):
    kind, text = _kind_and_text(value)
    return kind == "win" or text.startswith("/")


def resolved_store_path(value, properties_file):
    if is_absolute_store(value):
        return value
    return str(Path(properties_file).parent / value)


def windows_key(path):
    """Comparable Windows path, or None for a POSIX path.

    8.3 short names and long names collapse when the parent exists, so
    C:/Users/ADMINI~1/... and /c/Users/Administrator/... are one checkout.
    """
    kind, text = _kind_and_text(path)
    if kind != "win":
        return None
    return Path(text).resolve(strict=False).as_posix().lower().rstrip("/")


def is_inside_checkout(store_path, source_root):
    store_win = windows_key(store_path)
    root_win = windows_key(source_root)
    if store_win is not None and root_win is not None:
        if not store_win or not root_win:
            return False
        return store_win == root_win or store_win.startswith(root_win + "/")
    if store_win is not None or root_win is not None:
        return False
    store_kind, store_text = _kind_and_text(store_path)
    root_kind, root_text = _kind_and_text(source_root)
    store_key = _collapse(store_kind, store_text)
    root_key = _collapse(root_kind, root_text)
    if not store_key or not root_key:
        return False
    return store_key == root_key or store_key.startswith(root_key + "/")


def main(argv=None):
    argv = sys.argv if argv is None else argv
    source_root = None
    if len(argv) == 4 and argv[1] == "--outside-root":
        source_root = argv[2]
        prop_arg = argv[3]
    elif len(argv) == 2:
        prop_arg = argv[1]
    else:
        print(
            "usage: storefile_properties.py [--outside-root SOURCE_ROOT] <key.properties>",
            file=sys.stderr)
        return 2
    try:
        raw = Path(prop_arg).read_bytes().decode("latin-1")
        value = store_file(raw)
    except (OSError, ValueError):
        print("storeFile: properties file could not be read", file=sys.stderr)
        return 2
    if value is None:
        return 2
    if source_root is None:
        sys.stdout.write(value + "\n")
        return 0
    resolved = resolved_store_path(value, Path(prop_arg))
    if is_inside_checkout(resolved, source_root):
        print("storeFile is inside the checkout", file=sys.stderr)
        return 2
    shown = value if is_absolute_store(value) else resolved
    sys.stdout.write(shown + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
