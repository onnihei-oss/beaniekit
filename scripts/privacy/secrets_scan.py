"""Regex secret scan of a folder (read-only). Usage: python3 -I secrets_scan.py DIR"""
import math, os, re, sys
from collections import Counter
RULES = {
 "openrouter": r"sk-or-v1-[0-9a-f]{40,}",
 "anthropic": r"sk-ant-(api|admin|oat)\d{2}-[A-Za-z0-9_-]{20,}",
 "openai": r"sk-(proj-|svcacct-|admin-)?[A-Za-z0-9_-]{20,}T3BlbkFJ[A-Za-z0-9_-]{20,}|sk-[A-Za-z0-9]{40,}",
 "github": r"gh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{50,}",
 "aws key id": r"\b(AKIA|ASIA)[0-9A-Z]{16}\b",
 "aws secret": r"(?i)aws.{0,20}secret.{0,20}['\"][A-Za-z0-9/+=]{40}['\"]",
 "slack": r"xox[baprs]-[A-Za-z0-9-]{10,}|hooks\.slack\.com/services/[A-Z0-9/]+",
 "google api": r"AIza[0-9A-Za-z_-]{35}",
 "google oauth": r"ya29\.[0-9A-Za-z_-]{20,}|[0-9]+-[0-9a-z]{32}\.apps\.googleusercontent\.com",
 "stripe": r"\b[rs]k_(live|test)_[0-9A-Za-z]{20,}",
 "private key": r"-----BEGIN [A-Z ]*PRIVATE KEY-----",
 "jwt": r"\beyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}",
 "basic auth url": r"[a-z]+://[^/\s:@'\"]+:[^/\s:@'\"]+@[^\s'\"]+",
 "generic assignment": r"(?i)\b(api[_-]?key|secret|token|password|passwd)\b\s*[:=]\s*['\"][^'\"\s]{12,}['\"]",
}
def entropy(s):
    c = Counter(s); return -sum(n / len(s) * math.log2(n / len(s)) for n in c.values())
root = sys.argv[1]; hits = []
for d, dirs, files in os.walk(root):
    dirs[:] = [x for x in dirs if x not in (".git", ".build")]
    for f in files:
        p = os.path.join(d, f); rel = os.path.relpath(p, root)
        try: b = open(p, "rb").read()
        except OSError: continue
        if b"\x00" in b[:8192]: continue
        t = b.decode("utf-8", "replace")
        for n, line in enumerate(t.splitlines(), 1):
            for name, rx in RULES.items():
                for m in re.finditer(rx, line):
                    hits.append((name, rel, n, m.group(0)[:60]))
            if os.path.splitext(f)[1] in (".json", ".yml", ".yaml", ".plist", ".env", ".toml", ".cfg", ".ini", ".sh"):
                for m in re.finditer(r"['\"]([A-Za-z0-9+/_=-]{32,})['\"]", line):
                    s = m.group(1)
                    if entropy(s) > 4.5 and not re.fullmatch(r"[0-9a-f]+", s):
                        hits.append(("high entropy", rel, n, s[:60]))
for h in hits: print("%-18s %s:%d  %s" % h)
print("total", len(hits))
