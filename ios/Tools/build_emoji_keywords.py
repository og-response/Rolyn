"""Generates Rolyn/Domain/EmojiKeywords.generated.swift.

Keyword data comes from Unicode CLDR emoji annotations (Unicode licence),
filtered down to the app's own emoji catalog. CLDR describes what an emoji
depicts, so abstract expense categories — rent, subscriptions, salary — have
no annotation anywhere; SUPPLEMENT below covers those by hand.

    python3 Tools/fetch-cldr-sources.py
    python3 Tools/build_emoji_keywords.py
    python3 Tools/build_emoji_keywords.py --verify-existing

Re-run after changing IconCatalog.swift (regenerate Tools/emoji-catalog.json
first, see Tools/dump_icons.swift).
"""

import argparse
import hashlib
import json
import pathlib
import re
import sys

LOCALES = [
    "en", "sq", "bg", "bs", "ca", "cs", "cy", "da", "de", "el", "es",
    "et", "eu", "fi", "fr", "ga", "gl", "hr", "hu", "is", "it", "lb", "lt",
    "lv", "mk", "mt", "nl", "nn", "no", "pl", "pt", "ro", "sk", "sl",
    "sr", "sv", "uk",
]
LOCK_FILE = "Tools/cldr-source.lock.json"

# A keyword shared by this many emoji says nothing useful ("person", "face").
MAX_EMOJI_PER_KEYWORD = 6
MIN_KEYWORD_LENGTH = 3

# Expense categories are not objects, so CLDR cannot name them. Ordered by
# confidence: the first emoji is the one shown first.
SUPPLEMENT = {
    "🏠": ["rent", "housing", "mortgage", "apartment", "flat", "lease"],
    "🔄": ["subscriptions", "subscription", "recurring", "membership"],
    "🛒": ["groceries", "grocery", "shopping", "supermarket"],
    "💰": ["salary", "income", "wage", "paycheck", "payday"],
    "💡": ["utilities", "bills", "electricity", "gas bill", "water bill"],
    "📱": ["phone", "mobile", "cell", "cellphone", "phone bill"],
    "🛜": ["internet", "wifi", "wi-fi", "broadband"],
    "🏥": ["health", "medical", "doctor", "clinic", "hospital"],
    "🎓": ["education", "tuition", "courses", "course", "school", "studies",
           "academy", "academia", "university", "college", "student", "campus", "edu"],
    "🚌": ["commute", "fare", "transit", "transport", "bus ticket"],
    "🐶": ["pets", "pet", "vet", "veterinary"],
    "🎁": ["gifts", "gift", "present", "presents"],
    "🧾": ["taxes", "tax"],
    "💳": ["debt", "loan", "credit", "installment"],
    "🅿️": ["parking"],
    "💇": ["haircut", "barber", "hairdresser", "salon"],
    "🧹": ["cleaning", "housekeeping"],
    "🎬": ["entertainment"],
    # Short words cannot be matched by stem — three letters share a prefix with
    # half the dictionary — so every form a person might type is listed.
    "🏋️": ["gym", "fitness", "workout", "training", "membership"],
    "✍️": ["notary"],
    "🦷": ["dentist", "dental", "dentistry", "orthodontist"],
}


# Everyday nouns people name categories after. They are not brands, so the
# logo lookup must not fire on them — "coffee" would otherwise find a coffee
# shop chain and drop its logo into the avatar uninvited.
GENERIC_WORDS = [
    "coffee", "cafe",
    "food", "lunch", "dinner", "breakfast",
    "taxi", "ride",
    "fuel", "gas", "petrol",
    "medicine", "pharmacy", "drugs",
    "clothes", "clothing",
    "sport", "sports",
    "books", "book",
    "travel", "trip", "vacation",
    "restaurant", "diner",
]


def normalized(emoji: str) -> str:
    """CLDR keys carry no variation selector; the catalog often does."""
    return emoji.replace("️", "")


def sha256(path: pathlib.Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def load_lock(root: pathlib.Path) -> dict:
    path = root / LOCK_FILE
    try:
        lock = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise SystemExit(f"cannot read {LOCK_FILE}: {error}") from error
    if lock.get("schemaVersion") != 1:
        raise SystemExit(f"unsupported {LOCK_FILE} schema")
    return lock


def verify_existing(root: pathlib.Path, lock: dict) -> None:
    artifact = lock.get("generatedArtifact") or {}
    relative = artifact.get("path")
    expected = artifact.get("sha256")
    if not relative or not re.fullmatch(r"[0-9a-f]{64}", expected or ""):
        raise SystemExit(f"{LOCK_FILE} has no valid generated artifact pin")
    path = root / relative
    actual = sha256(path)
    if actual != expected:
        raise SystemExit(f"{relative} hash mismatch: expected {expected}, found {actual}")
    print(f"verified {relative} ({actual})", file=sys.stderr)


def cldr_payloads(root: pathlib.Path, lock: dict) -> dict[str, dict]:
    revision = lock.get("revision")
    files = lock.get("localeFiles") or {}
    if not isinstance(revision, str) or not re.fullmatch(r"[0-9a-f]{40}", revision):
        raise SystemExit(
            "CLDR regeneration is disabled: vendor the immutable source and set "
            f"its full commit plus locale hashes in {LOCK_FILE}"
        )
    if set(files) != set(LOCALES):
        raise SystemExit(f"{LOCK_FILE} must pin exactly these locales: {', '.join(LOCALES)}")

    local_root = root / str(lock.get("localRoot") or "")
    payloads: dict[str, dict] = {}
    for locale in LOCALES:
        entry = files[locale]
        relative = entry.get("path")
        expected = entry.get("sha256")
        if not relative or not re.fullmatch(r"[0-9a-f]{64}", expected or ""):
            raise SystemExit(f"invalid {locale} source pin in {LOCK_FILE}")
        path = local_root / relative
        try:
            actual = sha256(path)
        except OSError as error:
            raise SystemExit(
                f"missing pinned CLDR source {path}: run Tools/fetch-cldr-sources.py first"
            ) from error
        if actual != expected:
            raise SystemExit(
                f"CLDR {locale} hash mismatch: expected {expected}, found {actual}"
            )
        payloads[locale] = json.loads(path.read_text(encoding="utf-8"))
    return payloads


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--verify-existing",
        action="store_true",
        help="verify the checked-in generated artifact without CLDR source files",
    )
    arguments = parser.parse_args()
    root = pathlib.Path(__file__).resolve().parent.parent
    lock = load_lock(root)
    if arguments.verify_existing:
        verify_existing(root, lock)
        return

    payloads = cldr_payloads(root, lock)
    catalog = json.loads((root / "Tools/emoji-catalog.json").read_text())
    by_normalized = {normalized(e): e for e in catalog}

    keywords: dict[str, list[str]] = {}

    def add(keyword: str, emoji: str) -> None:
        keyword = keyword.strip().lower()
        if len(keyword) < MIN_KEYWORD_LENGTH:
            return
        bucket = keywords.setdefault(keyword, [])
        if emoji not in bucket:
            bucket.append(emoji)

    for locale in LOCALES:
        print(f"  {locale}…", file=sys.stderr)
        payload = payloads[locale]
        for raw_emoji, entry in payload["annotations"]["annotations"].items():
            emoji = by_normalized.get(normalized(raw_emoji))
            if emoji is None:
                continue
            for keyword in entry.get("default", []) + entry.get("tts", []):
                # A category name's unit is a word; the lookup splits on spaces
                # and matches each one, so multi-word CLDR phrases add only bulk.
                if " " in keyword.strip():
                    continue
                add(keyword, emoji)

    for emoji, words in SUPPLEMENT.items():
        if emoji not in catalog:
            raise SystemExit(f"SUPPLEMENT emoji {emoji} is not in the catalog")
        for word in words:
            add(word, emoji)

    # A keyword pointing at half the catalog is noise, not a hint. Supplement
    # keywords are curated, so they stay whatever the count.
    supplement_words = {w.lower() for words in SUPPLEMENT.values() for w in words}
    category_words = sorted(supplement_words | {w.lower() for w in GENERIC_WORDS})
    trimmed = {
        keyword: emoji
        for keyword, emoji in keywords.items()
        if len(emoji) <= MAX_EMOJI_PER_KEYWORD or keyword in supplement_words
    }

    lines = "\n".join(
        f"{keyword}\t{' '.join(emoji)}" for keyword, emoji in sorted(trimmed.items())
    )
    output = root / "Rolyn/Domain/EmojiKeywords.generated.swift"
    output.write_text(
        "// Generated by Tools/build_emoji_keywords.py — do not edit.\n"
        "// Source: Unicode CLDR emoji annotations (Unicode licence) plus a\n"
        "// curated supplement for abstract expense categories.\n"
        "\n"
        "enum EmojiKeywords {\n"
        "    /// One line per keyword: `keyword<TAB>emoji emoji …`, sorted by keyword.\n"
        "    /// A flat string rather than a dictionary literal: a literal of this\n"
        "    /// size costs compile time and is built eagerly at load.\n"
        "    static let raw = \"\"\"\n"
        f"{lines}\n"
        "\"\"\"\n"
        "\n"
        "    /// Words that name a category rather than a company. The brand\n"
        '    /// lookup skips these: "coffee" is a drink, not the chain called that.\n'
        "    static let categoryWords = \"\"\"\n"
        f"{chr(10).join(category_words)}\n"
        "\"\"\"\n"
        "}\n",
        encoding="utf-8",
    )
    print(f"{len(trimmed)} keywords → {output.relative_to(root)} "
          f"({output.stat().st_size // 1024} KB)", file=sys.stderr)


if __name__ == "__main__":
    main()
