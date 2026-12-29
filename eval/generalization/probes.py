"""Paired counterfactuals. All values are synthetic and the labels are explicit."""
from datetime import date, timedelta


def marked(template, label, value):
    prefix, suffix = template.split("{}")
    start = len(prefix.encode())
    return [prefix + value + suffix, [[label, start, start + len(value.encode())]]]


def pairs():
    for i in range(16):
        tag = f"Batch {chr(65 + i)}"
        name = ["Inés Rocha", "Dara Stone", "Chloé Beck", "Noor García"][i % 4]
        email = f"editor.{i}@example.org"
        phone = ["+44 20 7946 00", "+1 202 555 01", "+33 1 99 00 12 ", "+61 2 5550 01"][i % 4] + f"{i:02d}"
        day = date(2028, 1, 7) + timedelta(days=7 * i)
        month = "January February March April May".split()[day.month - 1]
        link = f"https://example.org:8443/desk/{i}?level=two"
        street = str(100 + i) + [" Willow Avenue", " Elm St", " King Road", " May Lane"][i % 4]
        for group, label, left, right, a, b in [
            ("heading", "person", "**Name:** {}", "**Nombre:** {}", name, name),
            ("markup", "person", "**Full Name:** {}", "Full Name: {}", name, name),
            ("newline", "email", "Mailbox\n{}", "Mailbox\r\n{}", email, email),
            ("byline", "person", "Filed by {}.", "Filed by {} | Approved", name, name),
            ("postal", "street_address", "Delivery address: {}, Leeds", "Dirección: {}, Leeds",
             street, street),
            ("phone", "phone", "Téléphone: {}", "Téléphone: {}", phone, phone.replace(" ", "-")),
            ("url", "url", "Visit {}.", "Visit [the portal]({}).", link, link),
            ("weekday", "date_time", "Filed {}.", "Filed {}.",
             f"Friday, {month} {day.day}, 2028", f"Friday, {day.day} {month} 2028")
        ]:
            if group in ("heading", "markup"):
                templates = [f"{tag}\nIntake desk\n{field}\n1. Verify" for field in (left, right)]
            elif group == "newline":
                templates = [tag + "\n" + left, tag + "\r\n" + right]
            else:
                templates = [f"{tag} — {field}" for field in (left, right)]
            yield group, marked(templates[0], label, a), marked(templates[1], label, b)


def negatives():
    for i in range(16):
        for text in [
            f"Release v2.{i+1}.40 build {81002+i} passed.",
            f"Queue depth {i+1} of 24, timeout 60 seconds.",
            f"Ratio {i+1}:100 on rack ZX-{701+i}-4102.",
            f"Worksheet {chr(65+i)}\nAssembly\n**Instructions:**\n1. Rotate clockwise"
        ]:
            yield [text, []]
