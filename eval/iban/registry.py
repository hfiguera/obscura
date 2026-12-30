"""Extract national layout facts from SWIFT's IBAN Registry, release 103."""
import argparse
import re
from pathlib import Path


def parse(text):
    structures = re.findall(r"^\s*IBAN structure\s+(\S+)", text, re.M)
    lengths = re.findall(r"^\s*IBAN length\s+(\d+)", text, re.M)
    examples = re.findall(r"^\s*IBAN electronic format example\s+(\S+)", text, re.M)
    if not len(structures) == len(lengths) == len(examples) == 89:
        raise ValueError("Expected 89 national formats, lengths and examples")

    rows = {}
    for structure, length, value in zip(structures, lengths, examples):
        match = re.fullmatch(r"([A-Z]{2})2!n((?:\d+![nac])+)", structure)
        if not match:
            raise ValueError(f"Unexpected structure {structure}")
        country, bban = match.groups()
        mask = "".join(kind * int(n) for n, kind in re.findall(r"(\d+)!([nac])", bban))
        classes = {"a": "[A-Z]", "n": "[0-9]", "c": "[A-Z0-9]"}
        pattern = country + "[0-9]{2}" + "".join(classes[ch] for ch in mask)
        if country in rows or len(mask) + 4 != int(length) or not re.fullmatch(pattern, value):
            raise ValueError(f"Duplicate country or inconsistent layout for {country}")
        number = int("".join(str(int(ch, 36)) for ch in value[4:] + country + "00"))
        if 98 - number % 97 != int(value[2:4]):
            raise ValueError(f"Invalid example checksum for {country}")
        rows[country] = (length, mask)
    return rows, examples


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("registry_text", type=Path)
    parser.add_argument("--examples", type=Path, help="Local input for run.exs")
    args = parser.parse_args()
    formats, examples = parse(args.registry_text.read_text(encoding="utf-8"))
    if args.examples:
        args.examples.write_text("\n".join(examples) + "\n", encoding="ascii")
    print("country,length,bban")
    for country, (length, mask) in sorted(formats.items()):
        print(country, length, mask, sep=",")
