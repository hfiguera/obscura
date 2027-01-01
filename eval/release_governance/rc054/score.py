"""Compare the private 0.5.3 and 0.5.4 replays without exporting inputs."""
import argparse
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from rc051.score import accuracy, measure, paired
from review import latency_alert


def score(work, candidate, alerts):
    paired.BASE = "f48c7311a1eb9b74c095096c925ce0f349c066cb"
    paired.RELEASE = candidate
    timings = {profile: measure(work / "timing", profile) for profile in paired.PROFILES}
    flagged = [name for name, timing in timings.items() if latency_alert(timing)]
    if alerts:
        return " ".join(flagged)
    result = accuracy(work)
    for name, row in result["profiles"].items():
        row["timing"] = timings[name]
        if name in flagged:
            row["repeat"] = measure(work / "repeat", name)
    return json.dumps(result, indent=2, sort_keys=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("work", type=Path)
    parser.add_argument("--candidate", required=True)
    parser.add_argument("--alerts", action="store_true")
    args = parser.parse_args()
    print(score(args.work, args.candidate, args.alerts))
