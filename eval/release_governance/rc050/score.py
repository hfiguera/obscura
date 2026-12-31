"""Replay the frozen paired scorer with the 0.5.0 revisions and repeat policy."""
import argparse
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from rc040 import score as paired
from review import latency_alert


if __name__ == "__main__":
    # The frozen scorer uses these constants for both reporting and timing checks.
    paired.BASE = "df783413c7bc8d4896ee73da5aacca0b39a7bcab"
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("work", type=Path)
    parser.add_argument("--candidate", default="dd48ca02327f7b9e540be110599880ec0b8f7e11")
    args = parser.parse_args()
    paired.RELEASE = args.candidate
    work = args.work
    report = paired.aggregate(work)
    for profile, result in report["profiles"].items():
        timing = paired.measure(work / "timing", profile)
        result["timing"] = timing
        if latency_alert(timing):
            result["repeat"] = paired.measure(work / "repeat", profile)
    print(json.dumps(report, indent=2, sort_keys=True))
