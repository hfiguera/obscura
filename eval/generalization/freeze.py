"""Build a fixed private sample. This step never loads a recognizer."""
import json
import sys
from pathlib import Path

from probes import negatives, pairs

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "release_candidate"))
from prepare import SOURCE, annotate, digest, normalized, pq, select, verify_disjoint
from score import SAMPLE, check

URCHADE = "78680af45ca6b1175c502db2eec441933de7383f440fc0f0bae46a72be13c0c7"
SIZES = {"gretel": 2048, "urchade": 512, "pairs": 256, "negative": 64}
MAPPING = {
    "person": "person", "address": "location", "location": "location", "city": "location",
    "state": "location", "country": "location", "phone number": "phone",
    "mobile phone number": "phone", "email": "email", "email address": "email",
    "date": "date_time", "date of birth": "date_time", "birth date": "date_time",
    "birthdate": "date_time", "date_of_birth": "date_time", "time": "date_time",
    "social security number": "us_ssn", "credit card number": "credit_card",
    "ip address": "ip_address",
}


def encode(rows):
    return json.dumps(rows, ensure_ascii=False, separators=(",", ":")).encode()


def convert(row):
    tokens = row["tokenized_text"]
    offsets = [0]
    for token in tokens:
        offsets.append(offsets[-1] + len(token.encode()) + 1)
    spans = []
    for first, last, label in row["ner"]:
        check(0 <= first <= last < len(tokens))
        start, end = offsets[first], offsets[last+1] - 1
        check(start < end)
        spans.append([MAPPING.get(label.casefold(), "other"), start, end])
    return [" ".join(tokens), spans]


def choose(rows, count, seen, text_of, convert_row):
    ordered = sorted(rows, key=lambda row: digest(text_of(row).encode()))
    selected = []
    for row in ordered:
        key = normalized(text_of(row))
        if key in seen:
            continue
        item = convert_row(row)
        if item[1] is None:
            continue
        seen.add(key)
        selected.append(item)
        if len(selected) == count:
            return selected
    raise ValueError("Insufficient distinct inputs")


def build(train, source, dev, prior):
    check(digest(train.read_bytes()) == SOURCE and digest(source.read_bytes()) == URCHADE)
    old = select(train)
    check(digest(encode(old)) == SAMPLE)
    seen = {normalized(t) for t, _ in old}
    seen.update(normalized(" ".join(r["tokenized_text"])) for r in json.loads(prior.read_bytes()))
    gretel = choose(pq.read_table(train, columns=["text", "entities"]).to_pylist(),
                    SIZES["gretel"], seen, lambda r: r["text"], lambda r: [r["text"], annotate(r)])
    urchade = choose(json.loads(source.read_bytes()), SIZES["urchade"], seen,
                     lambda r: " ".join(r["tokenized_text"]), convert)
    probes = [case for _, a, b in pairs() for case in (a, b)]
    sections = [gretel, urchade, probes, list(negatives())]
    check(list(map(len, sections)) == list(SIZES.values()))
    rows = [row for section in sections for row in section]
    verify_disjoint(rows, dev, prior)
    # CRLF/LF probes are deliberately identical after whitespace normalization.
    check(len({t for t, _ in rows}) == len(rows))
    check(all(normalized(t) not in seen for t, _ in rows[2560:]))
    return rows


if __name__ == "__main__":
    train, source, dev, prior, out = map(Path, sys.argv[1:])
    data = encode(build(train, source, dev, prior))
    check(digest(data) == json.loads((HERE / "manifest.json").read_bytes())["sample"])
    print(digest(data))
    out.write_bytes(data)
