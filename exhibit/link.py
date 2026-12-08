# link.py - USB plus WiFi for the Survive the Vent Pico W
#
# MATLAB talks to the Pico one line at a time. With this module the same lines can come in over USB (belt_bench,
# or the game on a computer) or over WiFi (the game on the tablet), and every reply goes out on both, so nothing
# else in main.py has to know which one is used.
#
# WiFi: the Pico runs its own network, SurviveTheVent (password miamivice), and listens at 192.168.4.1 port
# 7777. The tablet joins that network (it has no internet, and the game needs none) and connects there. One
# connection at a time: a new one replaces the old, so restarting the game just reconnects.
#
# The tablet's browser: the Pico also serves the game itself as a web page on port 80, so a tablet that can't
# run MATLAB (Android, iPad) opens http://192.168.4.1 and plays. The page sends each command as
# GET /cmd?c=CAVE_ENTER; the answer is every line the program prints, as it prints them, and it ends at the
# DONE line. GET /stop stops a belt move or a drill spin (like the bench's stop button). The page is
# index.html.gz, next to main.py on the Pico (made by survive_the_vent("build")). main.py adds more pages
# with link.route (the play log at /log).
#
# Use in main.py:
#     import link
#     link.start()
#     print = link.say              # every print also goes to the WiFi connection
#     ...
#     line = link.readline(10)      # a line from USB or WiFi, or None if none came in 10 ms
#
# Starting WiFi never blocks and never stops the program: if anything fails, USB keeps working.

import sys
import time
import select
try:
    import network                  # only on the Pico W
except ImportError:
    network = None

PORT = 7777
HTTP_PORT = 80
PAGE = "index.html.gz"              # the tablet game, gzipped
AP_SSID = "SurviveTheVent"
AP_PASSWORD = "miamivice"           # WPA2 needs at least 8 characters

_print = print                      # the real print, before main.py replaces its own
_poll = select.poll()
_poll.register(sys.stdin, select.POLLIN)
_srv = None                         # listening TCP socket
_cli = None                         # the connected game, or None
_buf = b""                          # part of a line from the WiFi connection
_hsrv = None                        # listening HTTP socket (the tablet's browser)
_http = None                        # the browser request whose command is running, or None
_back = []                          # lines printed while no browser request was open (button presses)
_pend = []                          # browser connections whose request hasn't arrived yet: [socket, when]
_routes = {}                        # extra pages: path -> function giving (content type, text, download name)


def _ms():
    try:
        return time.ticks_ms()
    except AttributeError:
        return int(time.monotonic() * 1000)


def _since(t):
    try:
        return time.ticks_diff(time.ticks_ms(), t)
    except AttributeError:
        return _ms() - t


def start():
    """Start the Pico's own network and listen on PORT. Returns right away."""
    global _srv, _hsrv
    if network is None:
        if sys.implementation.name == "micropython":
            _print("WIFI not available: this MicroPython has no network module (needs the Pico W build)")
        return
    try:
        import socket
        ap = network.WLAN(network.AP_IF)
        try:
            ap.config(ssid=AP_SSID, key=AP_PASSWORD)
        except Exception:
            ap.config(essid=AP_SSID, password=AP_PASSWORD)
        ap.active(True)
        try:
            ap.config(pm=0xa11140)   # WiFi power saving off: with it on, the chip sleeps between beacons and is
        except Exception:            # slow to answer a tablet that is joining (its address request went unanswered)
            pass
        s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        s.bind(socket.getaddrinfo("0.0.0.0", PORT)[0][-1])
        s.listen(1)
        s.setblocking(False)
        _poll.register(s, select.POLLIN)
        _srv = s
        _print("WIFI network %s (password %s), %s port %d" % (AP_SSID, AP_PASSWORD, ap.ifconfig()[0], PORT))
        try:
            h = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
            h.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            h.bind(socket.getaddrinfo("0.0.0.0", HTTP_PORT)[0][-1])
            h.listen(4)
            h.setblocking(False)
            _poll.register(h, select.POLLIN)
            _hsrv = h
            _print("WIFI tablet game at http://%s%s" % (ap.ifconfig()[0], "" if HTTP_PORT == 80 else ":%d" % HTTP_PORT))
        except Exception as e:
            _print("WIFI tablet page off (" + str(e) + ")")
    except Exception as e:
        _print("WIFI off (" + str(e) + ")")


def _drop():
    global _cli, _buf
    if _cli is not None:
        try:
            _poll.unregister(_cli)
        except Exception:
            pass
        try:
            _cli.close()
        except Exception:
            pass
    _cli = None
    _buf = b""


def _accept():
    global _cli
    try:
        c, addr = _srv.accept()
    except Exception:
        return
    _drop()                          # a new connection replaces the old one
    try:
        c.settimeout(1)
    except Exception:
        pass
    _cli = c
    _poll.register(c, select.POLLIN)
    _print("WIFI connected from " + str(addr[0] if isinstance(addr, tuple) else addr))


def _recv():
    """Read what the WiFi connection sent; False if it closed."""
    global _buf
    try:
        data = _cli.recv(256)
    except Exception:
        data = b""
    if not data:
        _drop()
        return False
    _buf += data
    return True


def route(path, fn):
    """Serve another page: fn() returns (content type, text, file name to download as or None)."""
    _routes[path] = fn


def _send(c, data):
    if hasattr(c, "sendall"):
        c.sendall(data)
    else:
        c.write(data)


def _http_close():
    global _http
    if _http is not None:
        try:
            _http.close()
        except Exception:
            pass
    _http = None


def _unquote(s):
    out = s.replace("+", " ").split("%")
    res = out[0]
    for part in out[1:]:
        try:
            res += chr(int(part[:2], 16)) + part[2:]
        except ValueError:
            res += "%" + part
    return res


def _http_accept():
    """A browser connected. Nothing waits here: the connection is watched with the others and handled when
    its request arrives (browsers also open spare connections that never send anything; those are closed
    after 3 s). Waiting here used to hold everything up by 0.3 s per connection."""
    try:
        c, addr = _hsrv.accept()
    except Exception:
        return
    try:
        _poll.register(c, select.POLLIN)
        _pend.append([c, _ms()])
    except Exception:
        try:
            c.close()
        except Exception:
            pass


def _pend_find(obj):
    for p in _pend:
        if _is(obj, p[0]):
            return p
    return None


def _pend_drop(p, close):
    try:
        _poll.unregister(p[0])
    except Exception:
        pass
    if close:
        try:
            p[0].close()
        except Exception:
            pass
    if p in _pend:
        _pend.remove(p)


def _pend_purge():
    for p in list(_pend):
        if _since(p[1]) > 3000 or len(_pend) > 6:
            _pend_drop(p, True)


def _http_handle(p, moving):
    """The request on a waiting connection has arrived. Returns ("cmd", line) for a command to run,
    ("stop", None) for /stop, or (None, None) when it was answered here (the page, an error)."""
    global _http
    c = p[0]
    _pend_drop(p, False)
    try:
        c.settimeout(2)
        head = c.recv(1024)
        parts = head.split(b" ", 2)
        target = parts[1].decode() if len(parts) > 1 else "/"
        path, _, query = target.partition("?")
        if path == "/ping":            # the tablet app asking whether the exhibit is there
            _send(c, b"HTTP/1.0 200 OK\r\nContent-Type: text/plain\r\nCache-Control: no-store\r\n\r\nok\n")
            c.close()
            return None, None
        if path == "/stop":
            _send(c, b"HTTP/1.0 200 OK\r\nContent-Type: text/plain\r\nCache-Control: no-store\r\n\r\nok\n")
            c.close()
            return "stop", None
        if path == "/cmd":
            cmd = ""
            for kv in query.split("&"):
                if kv.startswith("c="):
                    cmd = _unquote(kv[2:]).strip()
            if moving or _http is not None or cmd in ("", "!") or "\n" in cmd:
                _send(c, b"HTTP/1.0 503 Busy\r\nContent-Type: text/plain\r\nCache-Control: no-store\r\n\r\nBUSY\n")
                c.close()
                return None, None
            _send(c, b"HTTP/1.0 200 OK\r\nContent-Type: text/plain\r\nCache-Control: no-store\r\n\r\n")
            _http = c
            while _back:             # what was printed since the last request (button presses)
                _send(c, _back.pop(0).encode())
            return "cmd", cmd + "\n"
        if path in _routes and _http is None:
            ctype, text, name = _routes[path]()
            head = "HTTP/1.0 200 OK\r\nContent-Type: %s\r\nCache-Control: no-store\r\n" % ctype
            if name:
                head += 'Content-Disposition: attachment; filename="%s"\r\n' % name
            _send(c, (head + "\r\n").encode())
            data = text.encode()
            for i in range(0, len(data), 1024):
                _send(c, data[i:i + 1024])
            c.close()
            return None, None
        if path in ("/", "/index.html", "/index.htm") and _http is None:
            try:
                f = open(PAGE, "rb")
            except OSError:
                _send(c, b"HTTP/1.0 404 Not Found\r\nContent-Type: text/plain\r\nCache-Control: no-store\r\n\r\n"
                         b"Survive the Vent: " + PAGE.encode() + b" is not on the Pico yet.\nPlug the Pico into the "
                         b"computer, run survive_the_vent(\"dev\") in MATLAB and click upload bench build.\n")
                c.close()
                return None, None
            _send(c, b"HTTP/1.0 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Encoding: gzip\r\n"
                     b"Cache-Control: no-store\r\n\r\n")
            buf = bytearray(1024)
            c.settimeout(8)          # a big page over weak WiFi: give each piece time
            while True:
                n = f.readinto(buf)
                if not n:
                    break
                _send(c, bytes(buf[:n]) if n < 1024 else buf)
            f.close()
            c.close()
            return None, None
        if path in ("/", "/index.html", "/index.htm"):
            # a command is running (a belt is moving): the browser tries again by itself in 2 s
            _send(c, b"HTTP/1.0 503 Busy\r\nContent-Type: text/html\r\nCache-Control: no-store\r\n\r\n"
                     b"<meta http-equiv=refresh content=2>The exhibit is busy, one moment...")
        elif path == "/favicon.ico":
            _send(c, b"HTTP/1.0 204 No Content\r\n\r\n")
        else:
            try:
                import os
                have = ", ".join(os.listdir())
            except Exception:
                have = "?"
            _send(c, b"HTTP/1.0 404 Not Found\r\nContent-Type: text/plain\r\nCache-Control: no-store\r\n\r\n"
                     b"Survive the Vent: no page at " + path.encode() + b"\nThe game is at http://192.168.4.1/\n"
                     b"Files on the Pico: " + have.encode() + b"\n")
        c.close()
    except Exception:
        try:
            c.close()
        except Exception:
            pass
        if _http is c:
            _http = None
    return None, None


def _is(obj, s):
    """poll() gives back the object on MicroPython and its file number on desktop Python."""
    if s is None:
        return False
    if obj is s:
        return True
    try:
        return isinstance(obj, int) and obj == s.fileno()
    except Exception:
        return False


def readline(timeout_ms=None):
    """Next line from USB or WiFi. With timeout_ms it gives up after that long and returns None, so the caller
    can do something else in between (the buttons); without it, it waits as long as it takes."""
    global _buf
    t0 = _ms()
    while True:
        if b"\n" in _buf:
            line, _buf = _buf.split(b"\n", 1)
            return line.decode() + "\n"
        if _pend:
            _pend_purge()
        wait = 200
        if timeout_ms is not None:
            wait = min(wait, timeout_ms - _since(t0))
            if wait < 0:
                return None
        for ev in _poll.poll(wait):
            obj = ev[0]
            if _is(obj, _srv):
                _accept()
            elif _is(obj, _hsrv):
                _http_accept()
            elif _is(obj, _cli):
                _recv()
            elif _pend_find(obj) is not None:
                kind, line = _http_handle(_pend_find(obj), False)
                if kind == "cmd":
                    return line
            else:
                return sys.stdin.readline()


def pending():
    """True if a character is waiting on USB or WiFi (the bench's stop button). Takes nothing."""
    if b"" != _buf:
        return True
    for ev in _poll.poll(0):
        obj = ev[0]
        if _is(obj, _srv):
            continue
        if _is(obj, _hsrv):
            _http_accept()
            continue
        if _is(obj, _cli):
            if _recv() and _buf:
                return True
            continue
        if _pend_find(obj) is not None:
            if _http_handle(_pend_find(obj), True)[0] == "stop":
                return True
            continue
        return True
    return False


def drain():
    """Throw away everything waiting on USB and WiFi (stale stop characters)."""
    global _buf
    _buf = b""
    for _ in range(64):
        got = False
        for ev in _poll.poll(0):
            obj = ev[0]
            if _is(obj, _srv) or _is(obj, _hsrv) or _pend_find(obj) is not None:
                continue
            got = True
            if _is(obj, _cli):
                _recv()
                _buf = b""
            else:
                sys.stdin.read(1)
        if not got:
            return


def say(*args, sep=" ", end="\n"):
    """print() that also sends to the WiFi connection and to the browser request that is running."""
    s = sep.join(str(a) for a in args) + end
    _print(s, end="")
    if _http is not None:
        try:
            _send(_http, s.encode())
        except Exception:
            _http_close()
        if s.startswith("DONE:"):
            _http_close()            # the command is finished: that ends the browser's request
    elif _hsrv is not None and not s.startswith("POS ") and s.strip() not in ("LUB", "DUB", "HIT", "VENT"):
        _back.append(s)
        if len(_back) > 20:
            del _back[0]
    if _cli is not None:
        try:
            b = s.encode()
            if hasattr(_cli, "sendall"):
                _cli.sendall(b)
            else:
                _cli.write(b)
        except Exception:
            _drop()
