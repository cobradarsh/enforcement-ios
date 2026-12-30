"""A stand-in for the Anthropic Messages API on this machine, for the tests: nothing real is sent anywhere.

python3 tests/mock_api.py <port>

It checks every request for what the real API refuses, and answers by the task it finds: notes on a part (quotes are
taken from the pages it was sent), the report, a plan, a review, better books, the Retention section, a drawing, a
question about the book (with two tool calls first).

The last part of the key picks the behaviour ("sk-ant-test-0000-<scenario>"):
  ok           a normal answer
  keyheader    refuses the Authorization header (401) and accepts x-api-key
  bad          refuses the key either way
  nofallback   400 while the request has "fallbacks" or the fallback beta header
  notitles     400 while the request asks for thinking titles
  refuse       stop_reason "refusal"
  busy         529 once, then a normal answer
  ramp         429 with retry-after 0 every third request
  streamerror  a stream that fails with an overloaded error once, then a normal one
  misfit       stop_reason "schema_enforcement_failed" with half an answer, every other time
  cutoff       stop_reason "max_tokens" with half an answer
  slow         a normal answer after 2 seconds
"""
import json
import re
import socketserver
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

FALLBACK_BETA = "server-side-fallback-2026-07-01"
TITLES_BETA = "thinking-display-titles-2026-12-01"
SEEN = {}
LOCK = threading.Lock()


def sentences(page):
    found = [s.strip() for s in re.split(r"(?<=[.!?])\s+", re.sub(r"\s+", " ", page)) if len(s.split()) >= 6]
    return found


def pages_in(text):
    return [(int(n), body) for n, body in re.findall(r'<page n="(\d+)"[^>]*>(.*?)</page>', text, re.S)]


def part_answer(text, hits):
    pages = pages_in(text)
    concepts, found = [], []
    for n, body in pages[:: max(1, len(pages) // 6)]:
        s = sentences(re.sub(r"<[^>]+>", " ", body))
        if not s:
            continue
        # One quote in four is wrong on purpose: the app has to notice.
        quote = s[0] if len(concepts) % 4 != 3 else "The author never wrote this sentence anywhere at all."
        concepts.append({"name": "Idea on page %d" % n, "kind": "method", "idea": "What page %d says in one sentence." % n,
                         "how": "Do it step by step.", "when": "When the moment comes.", "when_not": "Not in the book: when tired.",
                         "quote": " ".join(quote.split()[:30]), "page": n, "weight": 1 + n % 5})
        found.append({"concept": concepts[-1]["name"], "why": "It meets the situation.", "move": "Try it there.",
                      "moment": "Right after they speak.", "quote": concepts[-1]["quote"], "page": n, "fit": 1 + n % 5})
    first, last = (pages[0][0], pages[-1][0]) if pages else (1, 1)
    out = {"chapters": [{"title": "Part from page %d" % first, "gist": "What these pages say.", "from": first, "to": last}],
           "concepts": concepts}
    if hits:
        out["hits"] = found
    return out


def quotes_in(text):
    return [(int(n), q) for n, q in re.findall(r"quote \(p\. (\d+)\): (.+)", text)]


def report_answer(text):
    qs = quotes_in(text)[:10] or [(1, "")]
    return {"title": "", "author": "", "line": "Leave room, ask first, and name the exact number.",
            "thesis": "The book argues that calm beats pressure. It begins with silence, goes on to questions and ends with numbers.",
            "readers": "Everybody who has to ask for something.", "together": "The pause makes room for the question, the question for the number.",
            "concepts": [{"name": "Main idea %d" % (i + 1), "idea": "What this idea says, in two sentences. It matters.",
                          "how": "Do it in three steps.", "when": "At the first sign of silence.", "when_not": "When somebody is hurt.",
                          "quote": q, "page": n, "weight": 5 - i % 5} for i, (n, q) in enumerate(qs)],
            "limits": ["Few examples with groups."], "uses": [{"why": "The pause helps there.", "situation": "I have to ask for a raise."}]}


BETTER = [{"title": "The %s Better Book" % n, "author": "%s Writer" % n, "why": "It is about water, and that is what this needs.",
           "start": "Start with breathing out under water."} for n in ("First", "Second", "Third")]


def plan_answer(text, review):
    # The one situation of the tests for which every book is the wrong one.
    wrong = "learn to swim" in text
    qs = quotes_in(text)[:3] or [(1, "")]
    move = {"concept": "Main idea 1", "why": "It fits what was described.", "steps": ["Say it once.", "Count to five."], "say": ["What are you weighing?"],
            "moment": "Right after the number.", "signs": ["They look down."], "not_when": "When they are upset.", "fallback": "Ask a question.",
            "question": "Did you count to five?", "impact": 5}
    moves = [dict(move, name="Work out the number", phase="before", timing="Two days before", offset_minutes=-2880, repeat="once", quote=qs[0][1], page=qs[0][0]),
             dict(move, name="Count to five", phase="during", timing="After the number", offset_minutes=0, repeat="once", quote="Not a sentence of this book, really not.", page=2),
             dict(move, name="Practise the pause", phase="before", timing="Every day until then", offset_minutes=None, repeat="daily", quote="", page=None),
             dict(move, name="Write the note", phase="after", timing="The same evening", offset_minutes=240, repeat="once", quote=qs[-1][1], page=qs[-1][0])]
    out = {"title": "Asking for a raise", "diagnosis": "You talk on when it goes quiet. The book has a cure for that.", "moves": moves,
           "avoid": [{"what": "Three small steps back", "why": "They teach waiting.", "page": 3}], "cue_lines": ["Ask first.", "Count to five."],
           "first_words": "May I ask you something first?", "if_stuck": "What are you weighing?", "first_step": "Write down three results.",
           "missing": ["Who decides."], "verdict": "This is the wrong book: it says nothing about water." if wrong else "A good fit.",
           "fit": 1 if wrong else 4, "other_books": BETTER if wrong else []}
    if review:
        out["review"] = "The question worked. The pause was too short, so practise it."
    return out


WORDS = [("Paws", "#D9822B"), ("Hook", "#2F7F9E"), ("Axe", "#C9A227"), ("Door", "#8E4B6E"), ("Cone", "#4C7A5A"), ("Moon", "#4F5D95"), ("Ladder", "#A0522D")]


def retention_answer():
    pegs = ["tie", "Noah", "Ma", "rye", "law", "shoe", "cow"]
    return {"crux": "Leave room: pause, ask, and name the number.",
            "pictures": [{"keyword": w, "idea": "The idea behind %s." % w, "sound": "It sounds like %s." % w.lower(),
                          "scene": "A thousand giant %s dance on the table and shout." % w.lower(), "decode": "The dance is the idea.",
                          "link": "They fall into the next picture.", "peg": pegs[i], "peg_scene": "It wears the %s." % pegs[i], "place": ["front door", "hallway", "kitchen", "sofa", "bath", "bed", "roof"][i],
                          "place_scene": "It waits there.", "page": i + 1, "color": c} for i, (w, c) in enumerate(WORDS)],
            "center": "Leave room", "branches": [{"word": w.upper(), "twigs": ["one", "two", "three"][: 2 + i % 2], "color": c} for i, (w, c) in enumerate(WORDS[:5])],
            "letters": "Please Have A Drink, Cousin Moon Lady", "letters_meaning": "P for Paws, H for Hook, A for Axe."}


DRAWING = ('Here it is:\n<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 800 800" onload="alert(1)"><rect width="800" height="800" fill="%s"/>'
           '<script>alert(1)</script><circle cx="400" cy="380" r="220" fill="#fff3c4" stroke="#222" stroke-width="16"/><circle cx="330" cy="340" r="26"/>'
           '<circle cx="470" cy="340" r="26"/><path d="M300 460q100 90 200 0" fill="none" stroke="#222" stroke-width="16"/>'
           '<g><animateTransform attributeName="transform" type="rotate" values="0 400 400;360 400 400" dur="6s" repeatCount="indefinite"/>'
           '<rect x="380" y="60" width="40" height="80" rx="16" fill="#e2483d"/></g></svg>')


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *args):
        sys.stderr.write("mock: " + fmt % args + "\n")

    def send(self, code, body, headers=None):
        data = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        for k, v in (headers or {}).items():
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(data)

    def error(self, code, msg, kind="invalid_request_error", headers=None):
        sys.stderr.write("mock: %d %s\n" % (code, msg))
        self.send(code, {"type": "error", "error": {"type": kind, "message": msg}}, headers)

    def allowed(self):
        auth = self.headers.get("Authorization", "")
        key, how = (auth[7:], "bearer") if auth.startswith("Bearer ") else (self.headers.get("x-api-key", ""), "header")
        scenario = key.rsplit("-", 1)[-1]
        if not key.startswith("sk-ant-") or scenario == "bad":
            self.error(401, "invalid x-api-key", "authentication_error")
            return None
        if scenario == "keyheader" and how == "bearer":
            self.error(401, "Invalid bearer token", "authentication_error")
            return None
        return scenario

    def do_GET(self):
        if self.path == "/health":
            return self.send(200, {"ok": True})
        if self.path.startswith("/v1/models"):
            if self.allowed() is None:
                return None
            return self.send(200, {"data": [{"id": "claude-opus-5-6"}], "has_more": False})
        return self.error(404, "not found", "not_found_error")

    def do_POST(self):
        raw = self.rfile.read(int(self.headers.get("Content-Length", "0")))
        if self.path != "/v1/messages":
            return self.error(404, "not found", "not_found_error")
        scenario = self.allowed()
        if scenario is None:
            return None
        try:
            body = json.loads(raw)
        except ValueError:
            return self.error(400, "mock: body is not JSON")
        problems = self.problems(body)
        if problems:
            return self.error(400, "mock: malformed request: " + ", ".join(problems))
        with LOCK:
            count = SEEN.get(scenario, 0)
            SEEN[scenario] = count + 1
        betas = self.headers.get("anthropic-beta", "")
        if scenario == "nofallback" and "fallbacks" in body:
            return self.error(400, "fallbacks: Extra inputs are not permitted")
        if scenario == "notitles" and TITLES_BETA in betas:
            return self.error(400, "Unexpected value(s) `%s` for the `anthropic-beta` header." % TITLES_BETA)
        if scenario == "busy" and count == 0:
            return self.error(529, "Overloaded", "overloaded_error", {"retry-after": "0"})
        if scenario == "ramp" and count % 3 == 1:
            return self.error(429, "This request would exceed your organization's rate limit", "rate_limit_error", {"retry-after": "0"})
        if scenario == "slow":
            time.sleep(2)
        if scenario == "refuse":
            return self.sse(body["model"], [], [], "refusal")
        if scenario == "streamerror" and count == 0:
            return self.sse(body["model"], [], [], "error")
        task, blocks, stop = self.answer(body)
        display = (body.get("thinking") or {}).get("display", "")
        thoughts = {"titles": ["Reading the pages about silence.\n", "", "Weighing what matters most.\n"]}.get(display, [""])
        sys.stderr.write("mock: task %s, %d messages, %s, thinking %s\n" % (task, len(body["messages"]), body["model"], display or "-"))
        if blocks and blocks[-1]["type"] == "text" and (scenario == "cutoff" or (scenario == "misfit" and count % 2 == 0)):
            t = blocks[-1]["text"]
            blocks[-1]["text"] = t[: len(t) // 2]
            stop = "max_tokens" if scenario == "cutoff" else "schema_enforcement_failed"
        return self.sse(body["model"], thoughts, blocks, stop)

    def problems(self, body):
        """What the real API answers with a 400."""
        out = []
        if self.headers.get("anthropic-version") != "2026-10-21":
            out.append("anthropic-version")
        model = body.get("model", "")
        if not model.startswith("claude-"):
            out.append("model")
        if not isinstance(body.get("max_tokens"), int) or body["max_tokens"] > 128000:
            out.append("max_tokens")
        msgs = body.get("messages") or []
        if not msgs or msgs[0].get("role") != "user" or msgs[-1].get("role") != "user":
            out.append("messages")
        for m in msgs:
            c = m.get("content")
            if not c or (isinstance(c, str) and not c.strip()):
                out.append("an empty message")
            for b in c if isinstance(c, list) else []:
                if b.get("type") == "text" and not b.get("text", "").strip():
                    out.append("an empty text block")
        calls = [b["id"] for m in msgs if isinstance(m["content"], list) for b in m["content"] if b.get("type") == "tool_use"]
        results = [b["tool_use_id"] for m in msgs if isinstance(m["content"], list) for b in m["content"] if b.get("type") == "tool_result"]
        if calls != results:
            out.append("tool calls and results do not match")
        for m in msgs:
            if m.get("role") == "assistant" and isinstance(m["content"], list) and any(b.get("type") == "tool_use" for b in m["content"]):
                if not any(b.get("type") == "thinking" and b.get("signature") == "sig-mock" for b in m["content"]):
                    out.append("a thinking block is missing or changed")
        effort = (body.get("output_config") or {}).get("effort")
        if effort not in ("low", "medium", "high"):
            out.append("effort")
        for forbidden in ("temperature", "top_p", "top_k", "budget_tokens", "tool_choice"):
            if forbidden in body:
                out.append(forbidden)
        thinking = body.get("thinking")
        if thinking is not None and thinking.get("type") != "adaptive":
            out.append("thinking must be adaptive")
        betas = {b.strip() for b in self.headers.get("anthropic-beta", "").split(",") if b.strip()}
        if betas - {FALLBACK_BETA, TITLES_BETA}:
            out.append("an unknown beta")
        if ("fallbacks" in body) != (FALLBACK_BETA in betas):
            out.append("fallbacks and their beta header do not go together")
        if "fallbacks" in body and "haiku" in model:
            out.append("Haiku has no fallbacks")
        if ((thinking or {}).get("display") == "titles") != (TITLES_BETA in betas):
            out.append("titles and their beta header do not go together")
        fmt = (body.get("output_config") or {}).get("format")
        if fmt is not None:
            if fmt.get("type") != "json_schema" or not isinstance(fmt.get("schema"), dict):
                out.append("format")
            else:
                self.schema(fmt["schema"], out, "schema")
        for t in body.get("tools") or []:
            if not t.get("name") or t.get("input_schema", {}).get("type") != "object":
                out.append("a tool")
        if body.get("stream") is not True:
            out.append("a long request that is not streamed")
        return out

    def schema(self, node, out, path):
        allowed = {"type", "properties", "required", "additionalProperties", "items", "enum", "description", "anyOf"}
        if set(node) - allowed:
            out.append("%s: %s" % (path, sorted(set(node) - allowed)))
        if node.get("type") == "object":
            if node.get("additionalProperties") is not False or sorted(node.get("required", [])) != sorted(node.get("properties", {})):
                out.append(path + ": every key has to be required and no others allowed")
            for k, v in node.get("properties", {}).items():
                self.schema(v, out, path + "." + k)
        if "items" in node:
            self.schema(node["items"], out, path + "[]")
        for v in node.get("anyOf", []):
            self.schema(v, out, path)

    def answer(self, body):
        """The task, the blocks of the answer, and why it stops."""
        msgs = body["messages"]

        def words(m):
            c = m["content"]
            return c if isinstance(c, str) else "\n".join(b.get("text", "") for b in c if b.get("type") == "text")
        first = words(msgs[0])
        fmt = (body.get("output_config") or {}).get("format")
        keys = set(fmt["schema"].get("properties", {})) if fmt else set()
        if body.get("tools"):
            last = msgs[-1]["content"]
            results = [b for b in last if b.get("type") == "tool_result"] if isinstance(last, list) else []
            turns = 0
            for m in reversed(msgs):
                if m["role"] == "user" and not (isinstance(m["content"], list) and any(b.get("type") == "tool_result" for b in m["content"])):
                    break
                turns += m["role"] == "assistant"
            if turns == 0:
                return "search", [{"type": "tool_use", "id": "toolu_%d_1" % len(msgs), "name": "search_book", "input": {"words": "silence offer pause"}}], "tool_use"
            if turns == 1:
                found = " ".join(json.dumps(r.get("content")) for r in results)
                n = re.search(r'[pP]age[^0-9]{0,6}(\d+)', found)
                at = int(n.group(1)) if n else 1
                return "read", [{"type": "text", "text": "Let me read that page."},
                                {"type": "tool_use", "id": "toolu_%d_2" % len(msgs), "name": "read_pages", "input": {"from": at, "to": at + 1}}], "tool_use"
            return "answer", [{"type": "text", "text": "**Stay silent** right after a number is spoken [p. 2]. Count to five, then ask a question [pp. 2-3].\n\n- Not when somebody is hurt [p. 3].\n- Not on the phone: that is my own addition, not from the book."}], "end_turn"
        if keys == {"other_books"}:
            return "books", [{"type": "text", "text": json.dumps({"other_books": BETTER})}], "end_turn"
        if "crux" in keys:
            return "retention", [{"type": "text", "text": json.dumps(retention_answer())}], "end_turn"
        if "moves" in keys:
            return ("review" if "review" in keys else "plan"), [{"type": "text", "text": json.dumps(plan_answer(first, "review" in keys))}], "end_turn"
        if "thesis" in keys:
            return "report", [{"type": "text", "text": json.dumps(report_answer(first))}], "end_turn"
        if "chapters" in keys:
            return "part", [{"type": "text", "text": json.dumps(part_answer(first, "hits" in keys))}], "end_turn"
        if "<scene>" in first:
            m = re.search(r"<main_colour>(#[0-9A-Fa-f]{6})", first)
            return "draw", [{"type": "text", "text": DRAWING % (m.group(1) if m else "#888888")}], "end_turn"
        return "other", [{"type": "text", "text": "OK"}], "end_turn"

    def sse(self, model, thoughts, blocks, stop):
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Cache-Control", "no-cache")
        self.send_header("Connection", "close")
        self.end_headers()
        self.close_connection = True

        def event(kind, data):
            data["type"] = kind
            self.wfile.write(("event: %s\ndata: %s\n\n" % (kind, json.dumps(data))).encode())
            self.wfile.flush()
        try:
            event("message_start", {"message": {"id": "msg_mock", "type": "message", "role": "assistant", "model": model, "content": [], "stop_reason": None,
                                                "usage": {"input_tokens": 1000, "output_tokens": 1, "cache_read_input_tokens": 200, "cache_creation_input_tokens": 0}}})
            if stop == "error":
                event("error", {"error": {"type": "overloaded_error", "message": "Overloaded"}})
                return
            i = 0
            if thoughts:
                event("content_block_start", {"index": i, "content_block": {"type": "thinking", "thinking": "", "signature": ""}})
                for t in thoughts:
                    event("content_block_delta", {"index": i, "delta": {"type": "thinking_delta", "thinking": t}})
                    time.sleep(0.05)
                event("content_block_delta", {"index": i, "delta": {"type": "signature_delta", "signature": "sig-mock"}})
                event("content_block_stop", {"index": i})
                i += 1
            event("ping", {})
            for b in blocks:
                if b["type"] == "text":
                    event("content_block_start", {"index": i, "content_block": {"type": "text", "text": ""}})
                    t = b["text"]
                    size = max(40, len(t) // 24)
                    for k in range(0, len(t), size):
                        event("content_block_delta", {"index": i, "delta": {"type": "text_delta", "text": t[k:k + size]}})
                        time.sleep(0.01)
                else:
                    event("content_block_start", {"index": i, "content_block": {"type": "tool_use", "id": b["id"], "name": b["name"], "input": {}}})
                    t = json.dumps(b["input"])
                    for k in range(0, len(t), 9):
                        event("content_block_delta", {"index": i, "delta": {"type": "input_json_delta", "partial_json": t[k:k + 9]}})
                event("content_block_stop", {"index": i})
                i += 1
            delta = {"stop_reason": stop, "stop_sequence": None}
            if stop == "refusal":
                delta["stop_details"] = {"type": "refusal", "category": "other"}
            event("message_delta", {"delta": delta, "usage": {"output_tokens": 500}})
            event("message_stop", {})
        except (BrokenPipeError, ConnectionResetError):
            sys.stderr.write("mock: the app hung up\n")


class Server(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True

    def server_bind(self):
        socketserver.TCPServer.server_bind(self)
        self.server_name, self.server_port = "127.0.0.1", self.server_address[1]


if __name__ == "__main__":
    Server(("127.0.0.1", int(sys.argv[1]) if len(sys.argv) > 1 else 18765), Handler).serve_forever()
