"""Offline paired benchmark. Only offsets and durations go to the private cache."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
from time import perf_counter_ns

ROOT = Path(__file__).resolve().parents[2]
RUNNER = Path(__file__).with_name("run.exs").resolve()
GRETEL = ROOT / ".cache/efficient/gretel/heldout.json"
CACHE = ROOT / ".cache/phone-hybrid"
ENTITIES = ["PERSON", "LOCATION", "PHONE_NUMBER", "EMAIL_ADDRESS", "IP_ADDRESS",
            "CREDIT_CARD", "US_SSN", "DATE_TIME"]


def mix(tree, *args, data=None):
    return subprocess.check_output(["mix", "run", "--no-compile", str(RUNNER), *args],
                                   cwd=tree, input=data)


def reference(datasets):
    import presidio_analyzer
    import tldextract
    from presidio_analyzer import AnalyzerEngine
    from presidio_analyzer.predefined_recognizers import PhoneRecognizer

    source = ROOT / "inspiration/presidio/presidio-analyzer/presidio_analyzer"
    if Path(presidio_analyzer.__file__).resolve().parent != source.resolve():
        raise RuntimeError("Set PYTHONPATH to the local presidio-analyzer checkout")
    tldextract.extract = tldextract.TLDExtract(suffix_list_urls=(), cache_dir=None)
    engine = AnalyzerEngine()
    phone = PhoneRecognizer()

    def direct(t):
        return phone.analyze(t, ["PHONE_NUMBER"])

    def full(t):
        return engine.analyze(text=t, language="en", entities=ENTITIES)

    results = {}
    for name, rows in datasets.items():
        results[name] = {}
        for job, f in [("phone", direct), ("engine", full)]:
            for t, _ in rows[:40]:
                f(t)
            timings = []
            for t, _ in rows:
                start = perf_counter_ns()
                hits = f(t)
                ns = perf_counter_ns() - start
                spans = [[len(t[:s.start].encode()), len(t[:s.end].encode())]
                         for s in hits if s.entity_type == "PHONE_NUMBER"]
                timings.append([ns, spans])
            results[name][job] = timings
        print(name, len(rows), flush=True)
    return results


def main():
    os.umask(0o077)
    CACHE.mkdir(exist_ok=True)
    os.environ.update(MIX_ENV="test", ERL_FLAGS="+S 6:6")
    datasets = json.loads(mix(ROOT, "export", str(GRETEL)))
    data = json.dumps(datasets, sort_keys=True, ensure_ascii=False).encode()
    digest = hashlib.sha256(data).hexdigest()
    for key in sys.argv[1:]:
        version, pair = key.split("-")
        if version == "presidio":
            result = reference(datasets)
        else:
            tree = ROOT if version == "hybrid" else Path(os.environ["BASELINE"])
            result = json.loads(mix(tree, version, data=data))
        path = CACHE / f"{version}-{int(pair)}.json"
        path.write_text(json.dumps({"sha256": digest, "datasets": result}))
        print(key, "complete", flush=True)


if __name__ == "__main__":
    main()
