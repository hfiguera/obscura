"""Prepare a reproducible, local-only release sample before either run."""
import ast
import hashlib
import json
import re
import sys
import unicodedata
from pathlib import Path

import pyarrow.parquet as pq

from score import SAMPLE

EVAL = Path(__file__).resolve().parents[1]
sys.path.append(str(EVAL / "efficient"))
from prepare_accuracy import HASHES, LABELS, REVISION  # reuse the published Gretel mapping

SOURCE = "93169003eaa23d0499dbbe26794514216af22bc1bbee71b7b1e1f23edca5ce79"
SIZE = 1024


def digest(data):
    return hashlib.sha256(data).hexdigest()


def normalized(text):
    return " ".join(unicodedata.normalize("NFKC", text).casefold().split())


def annotate(row):
    text = row["text"]
    spans = set()
    for annotation in ast.literal_eval(row["entities"]):
        value = annotation["entity"]
        hits = list(re.finditer(r"(?<!\w)" + re.escape(value) + r"(?!\w)", text))
        if not hits or not value or not annotation["types"]:
            return None
        for label in annotation["types"]:
            for match in hits:
                spans.add((match.start(), match.end(), LABELS.get(label, "other")))
    merged = []
    for start, end, label in sorted(spans):
        if merged and label == merged[-1][2] == "person" and text[merged[-1][1]:start].isspace():
            start = merged.pop()[0]
        merged.append((start, end, label))
    return [[label, len(text[:i].encode()), len(text[:j].encode())] for i, j, label in merged]


def select(path):
    if digest(path.read_bytes()) != SOURCE:
        raise ValueError("Unexpected Gretel train file")
    rows = pq.read_table(path, columns=["text", "entities", "uid"]).to_pylist()
    rows.sort(key=lambda r: (digest(r["text"].encode()), r["uid"]))
    selected, seen = [], set()
    duplicates = incomplete = 0
    for row in rows:
        key = normalized(row["text"])
        if key in seen:
            duplicates += 1
            continue
        spans = annotate(row)
        if spans is None:
            incomplete += 1
            continue
        seen.add(key)
        selected.append([row["text"], spans])
        if len(selected) == SIZE:
            break
    if len(selected) != SIZE:
        raise ValueError("Incomplete selection")
    print(f"{REVISION}  duplicates={duplicates}  unaligned={incomplete}")
    return selected


def verify_disjoint(rows, dev, prior):
    if digest(prior.read_bytes()) != "5191c1765337c894c629cf2922f60b4f51d76f8f5d442d15b03285ab838a3e66":
        raise ValueError("Unexpected independent privacy selection")
    if digest(dev.read_bytes()) != "537df5cb1b7bb0be47caad06c6760f66bab8dda7a5ad0349cf0208ce4c8b2c52":
        raise ValueError("Unexpected development selection")
    previous = json.loads(dev.read_bytes())
    if len(previous) != 2648:
        raise ValueError("Incomplete development inputs")
    previous.extend(" ".join(r["tokenized_text"]) for r in json.loads(prior.read_bytes()))
    for split in ("development", "test"):
        previous.extend(r["text"] for r in json.loads((EVAL / f"redact_english/data/{split}.json").read_bytes()))
    for split in ("validation", "test"):
        path = EVAL.parent / f".cache/efficient/gretel/{split}.parquet"
        if digest(path.read_bytes()) != HASHES[split]:
            raise ValueError("Unexpected Gretel comparison file")
        previous.extend(pq.read_table(path, columns=["text"])["text"].to_pylist())
    overlap = {normalized(text) for text, _ in rows}.intersection(map(normalized, previous))
    if overlap:
        raise ValueError("Selection overlaps prior evaluation documents")
    print(f"Disjoint from {len(previous)} prior inputs")


if __name__ == "__main__":
    source, dev, prior, output = map(Path, sys.argv[1:])
    rows = select(source)
    verify_disjoint(rows, dev, prior)
    data = json.dumps(rows, separators=(",", ":"), ensure_ascii=False).encode()
    print(digest(data), sum(len(t.encode()) for t, _ in rows), sum(len(s) for _, s in rows))
    if digest(data) != SAMPLE:
        raise ValueError("Prepared sample differs from the frozen selection")
    output.write_bytes(data)
