"""A line as slow as that of a phone far away: a proxy that adds distance, the time a server needs to fetch what it does not have
near you, the slow start of TCP and a limited rate. For tool/far_view.dart, or for the whole app on Linux.

    python3 tool/slow_line.py PORT RTT_MS HOST=MS,HOST=MS DOWN_MBIT LOGFILE &
    https_proxy=http://127.0.0.1:PORT flutter test tool/far_view.dart

The second number is for the servers: how long one takes before it answers, by the end of its name. With UPSTREAM set to another
proxy the line goes on through that one."""
import asyncio, os, sys, time, json
from urllib.parse import urlparse
port, rtt, down = int(sys.argv[1]), float(sys.argv[2]) / 1000, float(sys.argv[4]) * 125000
thinks = [(h, float(ms) / 1000) for h, ms in (x.split('=') for x in sys.argv[3].split(','))]
blocked = [h for h in os.environ.get('BLOCK', '').split(',') if h]
log = open(sys.argv[5], 'w', buffering=1)
up = urlparse(os.environ.get('UPSTREAM', ''))
t0 = time.monotonic()
free = [0.0]   # when the shared line is free again
n = [0]
def say(**k): log.write(json.dumps({'t': round(time.monotonic() - t0, 3), **k}) + '\n')

async def serve(r, w):
    n[0] += 1; me = n[0]
    host = '?'
    try:
        head = await r.readuntil(b'\r\n\r\n')
        line = head.split(b'\r\n')[0].decode()
        host = line.split()[1].split(':')[0]
        think = next((t for h, t in thinks if host.endswith(h)), 0)
        if any(host.endswith(h) for h in blocked):
            say(c=me, e='blocked', host=host); await asyncio.sleep(60); w.close(); return
        if up.hostname:
            ur, uw = await asyncio.open_connection(up.hostname, up.port)
            uw.write(head); a = await ur.readuntil(b'\r\n\r\n')
        else:
            ur, uw = await asyncio.open_connection(host, int(line.split()[1].split(':')[1]))
            a = b'HTTP/1.1 200 OK\r\n\r\n'
        ok = b' 200' in a.split(b'\r\n')[0]
        say(c=me, e='open', host=host, ok=ok)
        await asyncio.sleep(rtt)            # the handshake of TCP
        w.write(a); await w.drain()
        if not ok: w.close(); uw.close(); return
        st = {'bursts': 0, 'since': 0.0, 'quiet': True, 'bytes': 0, 'gap': 0.0}
        qd, qu = asyncio.Queue(), asyncio.Queue()
        async def read_up():
            while True:
                b = await r.read(65536)
                if not b: qu.put_nowait((0, None)); return
                if st['quiet']:
                    st['quiet'] = False; st['bursts'] += 1; st['think'] = st['bursts'] >= 2; st['at'] = time.monotonic(); st['was'] = st['bytes']
                qu.put_nowait((time.monotonic() + rtt / 2, b))
        async def write_up():
            while True:
                t, b = await qu.get()
                if b is None: break
                await asyncio.sleep(max(0, t - time.monotonic()))
                uw.write(b); await uw.drain()
            try: uw.write_eof()
            except Exception: pass
        hold = [0.0]
        async def read_down():
            while True:
                b = await ur.read(16384)
                now = time.monotonic()
                if not b: qd.put_nowait((now, None)); return
                if not st['quiet']:
                    st['quiet'] = True
                    if st.get('think'): hold[0] = now + think
                qd.put_nowait((max(now, hold[0]) + rtt / 2, b))
        async def write_down():
            cwnd, sent, start, last = 14600.0, 0, time.monotonic(), 0.0
            while True:
                t, b = await qd.get()
                if b is None: break
                await asyncio.sleep(max(0, t - time.monotonic()))
                now = time.monotonic()
                if now - last > max(1.0, 4 * rtt): cwnd, sent, start = max(14600.0, cwnd / 2), 0, now
                i = 0
                while i < len(b):
                    if sent >= cwnd:
                        await asyncio.sleep(max(0, start + rtt - time.monotonic()))
                        cwnd, sent, start = min(cwnd * 2, 4e6), 0, time.monotonic()
                    k = int(min(len(b) - i, cwnd - sent, 8192)) or 1
                    now = time.monotonic(); free[0] = max(free[0], now) + k / down
                    await asyncio.sleep(max(0, free[0] - now))
                    w.write(b[i:i + k]); await w.drain()
                    i += k; sent += k; st['bytes'] += k; last = time.monotonic()
            w.close()
        ts = [asyncio.create_task(f()) for f in (read_up, write_up, read_down, write_down)]
        await asyncio.wait(ts, return_when=asyncio.ALL_COMPLETED)
    except Exception as e:
        say(c=me, e='err', host=host, why=type(e).__name__)
    finally:
        try: say(c=me, e='close', host=host, asked=max(0, st['bursts'] - 1), bytes=st['bytes'])
        except Exception: pass
        try: w.close()
        except Exception: pass
        try: uw.close()
        except Exception: pass

async def main():
    s = await asyncio.start_server(serve, '127.0.0.1', port, limit=1 << 20)
    async with s: await s.serve_forever()
asyncio.run(main())
