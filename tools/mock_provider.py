"""Deterministic OpenAI-compatible and Volcengine V3 mocks for local device acceptance."""

from argparse import ArgumentParser
from array import array
from base64 import b64encode
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from io import BytesIO
from math import pi, sin
from pathlib import Path
from urllib.parse import urlparse
import json
import time
import wave


MOCK_KEY = "xiaohe-test"
VOLC_MOCK_KEY = "companion-mock-key"
VOLC_ROUTE = "/api/v3/tts/unidirectional"
VOLC_AUDIO_FIXTURE = Path(__file__).with_name("fixtures") / "volc-tone.mp3"
TRANSCRIPT = "清晨经过老街，路边的桂花开了。"
MEMORY_TOKEN = "JASMINE_MEMORY_TOKEN"


def wav_sample():
    buf = BytesIO()
    with wave.open(buf, "wb") as out:
        out.setparams((1, 2, 16000, 0, "NONE", "not compressed"))
        samples = array(
            "h",
            (int(2800 * sin(2 * pi * 440 * k / 16000)) for k in range(12800)),
        )
        out.writeframes(samples.tobytes())
    return buf.getvalue()


class Handler(BaseHTTPRequestHandler):
    def log_message(self, fmt, *args):
        return

    def send_bytes(self, data, mime, status=200):
        self.send_response(status)
        self.send_header("Content-Type", mime)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def send_json(self, data, status=200):
        self.send_bytes(json.dumps(data, ensure_ascii=False).encode(), "application/json", status)

    def do_GET(self):
        if self.path == "/health":
            self.send_json({"ok": True})
        else:
            self.send_json({"error": "Unknown path"}, 404)

    def volc_speech(self, body):
        if self.headers.get("X-Api-Key") != VOLC_MOCK_KEY:
            self.send_json({"code": 401, "message": "Invalid Volcengine fixture key"}, 401)
            return
        resource = self.headers.get("X-Api-Resource-Id")
        if resource not in {"seed-tts-2.0", "seed-icl-2.0"} or not self.headers.get("X-Api-Request-Id"):
            self.send_json({"code": 400, "message": "Expected resource ID and request ID"}, 400)
            return
        try:
            payload = json.loads(body)
            params = payload["req_params"]
            audio_params = params["audio_params"]
            if (
                not isinstance(params["text"], str)
                or not params["text"].strip()
                or not isinstance(params["speaker"], str)
                or not params["speaker"].strip()
                or audio_params["format"] != "mp3"
                or audio_params["sample_rate"] != 24000
            ):
                raise ValueError("Expected text, speaker, and 24 kHz MP3")
        except (UnicodeError, ValueError, KeyError, TypeError):
            self.send_json({"code": 400, "message": "Invalid Volcengine fixture request"}, 400)
            return

        audio = VOLC_AUDIO_FIXTURE.read_bytes()
        chunk_size = 619
        packet_count = (len(audio) + chunk_size - 1) // chunk_size
        print(json.dumps({"case": "volc_speech", "packets": packet_count}), flush=True)

        def line(packet):
            data = (json.dumps(packet, ensure_ascii=False) + "\n").encode()
            self.wfile.write(f"{len(data):X}\r\n".encode() + data + b"\r\n")

        # Mirror the vendor's HTTP chunks, splitting audio inside MP3 frames so
        # that the test covers exact binary reconstruction across JSON lines.
        self.protocol_version = "HTTP/1.1"
        self.send_response(200)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Transfer-Encoding", "chunked")
        self.send_header("Connection", "close")
        self.end_headers()
        try:
            for offset in range(0, len(audio), chunk_size):
                encoded = b64encode(audio[offset : offset + chunk_size]).decode("ascii")
                line({"code": 0, "message": "", "data": encoded})
            line({"code": 20000000, "message": "OK", "data": None})
            self.wfile.write(b"0\r\n\r\n")
        except (BrokenPipeError, ConnectionResetError):
            pass  # Playback was cancelled while the fixture was being sent.

    def do_POST(self):
        path = urlparse(self.path).path
        size = int(self.headers.get("Content-Length", "0"))
        if size > 6_000_000:
            self.send_json({"error": "Fixture request is too large"}, 413)
            return
        body = self.rfile.read(size)
        if path == VOLC_ROUTE:
            self.volc_speech(body)
            return
        if self.headers.get("Authorization") != f"Bearer {MOCK_KEY}":
            self.send_json({"error": {"message": "Invalid test key"}}, 401)
            return
        if path.endswith("/audio/transcriptions"):
            if b'name="file"' not in body or b'name="model"' not in body or b"ftyp" not in body:
                self.send_json({"error": "Expected multipart M4A and model"}, 400)
                return
            print(json.dumps({"case": "transcription", "audio_bytes": size}), flush=True)
            self.send_json({"text": TRANSCRIPT})
            return
        try:
            payload = json.loads(body)
        except (UnicodeError, ValueError):
            self.send_json({"error": "Invalid request JSON"}, 400)
            return
        if path.endswith("/audio/speech"):
            if not payload.get("input") or not payload.get("voice") or not payload.get("model"):
                self.send_json({"error": "Expected input, voice, and model"}, 400)
                return
            print(json.dumps({"case": "speech", "format": payload.get("response_format")}), flush=True)
            self.send_bytes(wav_sample(), "audio/wav")
            return
        if path.endswith("/chat/completions"):
            messages = payload.get("messages", [])
            context = any(
                item.get("role") == "system" and MEMORY_TOKEN in item.get("content", "")
                for item in messages
            )
            parts = ["我记得，", "你之前提到过茉莉花茶。"] if context else ["我听到了。", "慢慢说，我在。"]
            print(json.dumps({
                "case": "chat", "stream": payload.get("stream", False), "memory_context": context,
            }), flush=True)
            if not payload.get("stream"):
                self.send_json({"choices": [{"message": {"content": "".join(parts)}}]})
                return
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream; charset=utf-8")
            self.send_header("Cache-Control", "no-cache")
            self.end_headers()
            for part in parts:
                event = {"choices": [{"delta": {"content": part}}]}
                self.wfile.write(f"data: {json.dumps(event, ensure_ascii=False)}\n\n".encode())
                self.wfile.flush()
                time.sleep(0.15)
            self.wfile.write(b"data: [DONE]\n\n")
            self.wfile.flush()
            return
        self.send_json({"error": "Unknown path"}, 404)


if __name__ == "__main__":
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("--host", default="127.0.0.1",
                        help="Bind host; use a specific LAN IP only for LAN testing")
    parser.add_argument("--port", type=int, default=18765)
    args = parser.parse_args()
    with ThreadingHTTPServer((args.host, args.port), Handler) as server:
        print(f"Local mock listening on {server.server_address}", flush=True)
        server.serve_forever()
