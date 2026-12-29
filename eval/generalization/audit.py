"""Score the two external sources and authored controls separately, with no raw output."""
import hashlib
import json
import sys
from collections import Counter, defaultdict
from pathlib import Path

from probes import negatives, pairs

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "release_candidate"))
from score import PROFILES, check, compare, covered

MANIFEST = json.loads((HERE / "manifest.json").read_bytes())
VERSIONS = ("tag", "main")


def split(rows):
    sections = {}
    cursor = 0
    for name, count, _, _ in MANIFEST["sections"]:
        sections[name] = rows[cursor:cursor+count]
        cursor += count
    check(len(rows) == cursor)
    return sections


def load_sample(path):
    data = path.read_bytes()
    check(hashlib.sha256(data).hexdigest() == MANIFEST["sample"])
    sections = split(json.loads(data))
    for name, _, size, annotations in MANIFEST["sections"]:
        rows = sections[name]
        check(sum(len(text.encode()) for text, _ in rows) == size)
        check(sum(len(gold) for _, gold in rows) == annotations)
    check(sections["pairs"] == [r for _, a, b in pairs() for r in (a, b)])
    check(sections["negative"] == list(negatives()))
    return sections


def validate_run(run, version):
    check(run["revision"] == MANIFEST["revisions"][version])
    check(run["sample"] == MANIFEST["sample"] and set(run["profiles"]) == set(PROFILES))
    return {p: split(run["profiles"][p]) for p in PROFILES}


def probe(row, observation):
    text, [goal] = row
    _, start, end = goal
    predictions, ranges = observation
    size = len(text.encode())
    for _, i, j in predictions:
        check(0 <= i < j <= size)
    replaced = covered(ranges, size)
    target = set(range(start, end))
    return target <= replaced, goal in predictions, len(replaced - target), target & replaced


def outcome(a, b):
    if a and b:
        return "both"
    if a or b:
        return "left_only" if a else "right_only"
    return "neither"


def paired(rows, before, after, groups):
    check(len(rows) == len(before) == len(after) == 2 * len(groups))
    results = defaultdict(lambda: dict(tag=Counter(), main=Counter(), newly_exposed=0))
    for index, group in enumerate(groups):
        entry = results[group]
        i = index * 2
        protected = {}
        for version, observed in zip(VERSIONS, (before, after)):
            left = probe(rows[i], observed[i])
            right = probe(rows[i+1], observed[i+1])
            counts = entry[version]
            counts["pairs"] += 1
            for j, metric in enumerate(("full", "exact")):
                counts[metric + "_" + outcome(left[j], right[j])] += 1
            counts.update(left_outside=left[2], right_outside=right[2])
            protected[version] = (left[3], right[3])
        for old, new in zip(protected["tag"], protected["main"]):
            entry["newly_exposed"] += len(old - new)
    losses = sum(r["newly_exposed"] for r in results.values())
    return dict(groups=results, newly_exposed=losses, checks={"no_losses": losses == 0})


def negative(rows, before, after):
    def summarize(outputs):
        counts = Counter(documents=0, replaced=0)
        for (text, gold), (predictions, ranges) in zip(rows, outputs, strict=True):
            check(not gold)
            size = len(text.encode())
            for _, i, j in predictions:
                check(0 <= i < j <= size)
            replaced = covered(ranges, size)
            counts.update(documents=int(bool(replaced)), replaced=len(replaced))
        return counts

    a, b = summarize(before), summarize(after)
    return dict(tag=a, main=b, checks={key: b[key] <= a[key] for key in a})


def assess(samples, tag, main):
    def section(name):
        return samples[name], tag[name], main[name]

    result = {name: compare(*section(name)) for name in ("gretel", "urchade")}
    result["pairs"] = paired(*section("pairs"), [g for g, _, _ in pairs()])
    result["negative"] = negative(*section("negative"))
    return result


def failures(profiles):
    return [f"{p}/{name}/{key}" for p, sources in profiles.items()
            for name, result in sources.items() for key, ok in result["checks"].items() if not ok]


def audit(sample, tag, main):
    samples = load_sample(sample)
    a, b = [validate_run(json.loads(path.read_bytes()), v)
            for path, v in zip((tag, main), VERSIONS)]
    profiles = {p: assess(samples, a[p], b[p]) for p in PROFILES}
    return dict(**MANIFEST, profiles=profiles, failed_checks=failures(profiles))


if __name__ == "__main__":
    report = audit(*map(Path, sys.argv[1:]))
    print(json.dumps(report, indent=2, sort_keys=True))
    sys.exit(1 if report["failed_checks"] else 0)
