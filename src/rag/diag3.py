import json
from pathlib import Path

from generate import answer

CHECK = [
    "How do I set up periodic background tasks with Celery?",
    "How do I protect my forms against cross-site request forgery?",
    "How do I use F expressions to update a field based on its current value?",
    "How do I customize the Django admin list display?",
    "How do I use class-based views to show a list of objects?",
    "How do I return a 404 if an object does not exist?",
]
qs = {}
for l in Path("eval_set/questions.jsonl").read_text(encoding="utf-8").splitlines():
    if l.strip():
        d = json.loads(l)
        qs[d["q"]] = d

for q in CHECK:
    out = answer(q)
    print("\nQ:", q)
    print("expected:", qs[q]["sources"])
    print("cited   :", sorted(set(out["sources"])))
    print("answer  :", out["answer"][:250].replace("\n", " "))