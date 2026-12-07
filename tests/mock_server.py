#!/usr/bin/env python3
"""Tiny stand-in for POST /api/notary/certify, so the action can be tested without using free quota.

Behavior is chosen by a marker inside the submitted content:
  PAYWALL -> 402 notary_paywall      SERVER_ERROR -> 500      TOO_LARGE -> 413
  BAD     -> 400 content_required    ANONPAY -> 402 anonymous_limit_reached
  UNVERIFIED -> 403 email_unverified INPROGRESS -> 409   RATE -> 429
  Authorization "Bearer badkey" -> 401   anything else -> 200 cert.v2-shaped response
The last request (headers + body) is written to the path in MOCK_LOG.
"""
import hashlib, json, os, sys, uuid
from http.server import BaseHTTPRequestHandler, HTTPServer

LOG = os.environ.get("MOCK_LOG", "/tmp/mock-last-request.json")
BASE = os.environ.get("MOCK_BASE", "https://certifieddata.io")

class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def _send(self, code, obj):
        data = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)
    def do_POST(self):
        n = int(self.headers.get("Content-Length", 0))
        raw = self.rfile.read(n)
        try:
            body = json.loads(raw)
        except Exception:
            return self._send(400, {"error": "content_required"})
        with open(LOG, "w") as f:
            json.dump({"path": self.path, "authorization": self.headers.get("Authorization"),
                       "repo": self.headers.get("X-CertifiedData-Repo"),
                       "content_type": self.headers.get("Content-Type"), "body": body}, f)
        if self.path != "/api/notary/certify":
            return self._send(404, {"error": "not_found"})
        c = body.get("content", "")
        if self.headers.get("Authorization") == "Bearer badkey":
            return self._send(401, {"error": "invalid_api_key", "message": "The API key or session is not valid."})
        if "ANONPAY" in c: return self._send(402, {"error": "anonymous_limit_reached", "message": "Anonymous notarizations from this network are used up."})
        if "UNVERIFIED" in c: return self._send(403, {"error": "email_unverified", "message": "Verify your account email."})
        if "INPROGRESS" in c: return self._send(409, {"error": "duplicate_in_progress", "message": "retry"})
        if "RATE" in c: return self._send(429, {"error": "rate_limited", "message": "slow down", "retry_after_seconds": 42})
        if not c or "BAD" in c: return self._send(400, {"error": "content_required", "message": "Request body must include a non-empty 'content' string."})
        if "PAYWALL" in c: return self._send(402, {"error": "notary_paywall", "message": "Your free notarizations have been used.", "checkout_url": "/api/notary/checkout", "upgrade_url": "/notary"})
        if "SERVER_ERROR" in c: return self._send(500, {"error": "notary_issuance_failed", "message": "Could not issue a notary certificate. Please try again."})
        if "TOO_LARGE" in c: return self._send(413, {"error": "content_too_large", "message": "Artifact exceeds the 5 MB notary limit."})
        cid = str(uuid.uuid4())
        h = hashlib.sha256(c.encode()).hexdigest()
        self._send(200, {"cert_id": cid, "schema_version": "cert.v2", "artifact_hash": f"sha256:{h}",
                         "artifact_name": body.get("filename"), "verify_url": f"{BASE}/verify/{cid}", "quota_source": "session"})

if __name__ == "__main__":
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8787
    HTTPServer(("127.0.0.1", port), H).serve_forever()
