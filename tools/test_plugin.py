"""A small plugin for testing Flickmoth, with no outside services.

Put film.mkv, eng.srt and spa.srt beside this file (any clip will do), run
`python3 tools/test_plugin.py`, and add http://127.0.0.1:8932/manifest.json in Plugins.
"""
import http.server, json, os
R = os.path.dirname(os.path.abspath(__file__)); L = "http://127.0.0.1:8932"
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        p = self.path
        print(p, self.headers.get("X-Test"), flush=True)
        def js(o): b = json.dumps(o).encode(); self.send_response(200); self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
        if p == "/manifest.json": return js({"id": "test.plugin", "version": "1", "name": "Test plugin", "description": "Serves one clip", "types": ["movie", "series"], "idPrefixes": ["tt", "show"], "resources": ["catalog", "meta", "stream", "subtitles"], "catalogs": [{"type": "movie", "id": "mine", "name": "My clips"}, {"type": "series", "id": "shows", "name": "My shows"}]})
        if p == "/setup/manifest.json": return js({"id": "test.setup", "name": "Needs setup", "resources": [], "types": [], "catalogs": [], "behaviorHints": {"configurationRequired": True}})
        eps = [{"id": f"show1:1:{i}", "title": f"Part {i}", "season": 1, "episode": i, "released": "2020-01-01"} for i in (1, 2, 3)]
        if p.startswith("/catalog/series"): return js({"metas": [{"id": "show1", "type": "series", "name": "Test Show", "poster": None}]})
        if p.startswith("/meta/series"): return js({"meta": {"id": "show1", "type": "series", "name": "Test Show", "videos": eps}})
        if p.startswith("/catalog"): return js({"metas": [{"id": "tt0063350", "type": "movie", "name": "Night of the Living Dead", "poster": None}]})
        if p.startswith("/stream"): return js({"streams": [{"name": "Clip\n1080p", "title": "Test clip\n60 MB", "url": L + "/film.mkv", "behaviorHints": {"proxyHeaders": {"request": {"X-Test": "yes, it works"}}}}, {"name": "Broken", "title": "Dead link", "url": L + "/gone.mkv"}, {"name": "Torrent", "title": "x", "infoHash": "ab"}]})
        if p.startswith("/subtitles"):
            codes = "eng spa eng hin tam tel ita ger por pob rus jpn kor chi ara tur pol dut swe dan nor fin cze hun rum gre heb tha".split()
            return js({"subtitles": [{"id": str(n), "lang": c, "url": f"{L}/{'spa' if c == 'spa' else 'eng'}.srt?{n}"} for n, c in enumerate(codes)]})
        p = p.split('?')[0]; f = R + p
        if p in ("/film.mkv", "/eng.srt", "/spa.srt") and os.path.exists(f):
            n = os.path.getsize(f); a, z = 0, n - 1; r = self.headers.get("Range")
            if r: x = r.split("=")[1].split("-"); a = int(x[0]); z = int(x[1]) if x[1] else z
            self.send_response(206 if r else 200); self.send_header("Accept-Ranges", "bytes"); self.send_header("Content-Length", str(z - a + 1))
            if r: self.send_header("Content-Range", f"bytes {a}-{z}/{n}")
            self.end_headers()
            with open(f, "rb") as h:
                h.seek(a); left = z - a + 1
                try:
                    while left > 0: b = h.read(min(1 << 18, left)); self.wfile.write(b); left -= len(b)
                except OSError: pass
            return
        self.send_response(404); self.end_headers()
http.server.ThreadingHTTPServer(("127.0.0.1", 8932), H).serve_forever()
