"""Build the offline picker from emoji-test.txt and CLDR en/ko annotations.

Inputs: Unicode Emoji 17.0 emoji-test.txt, CLDR 48 common/annotations and
common/annotationsDerived XML files. Run with the input directory as an argument.
"""
import gzip
import json
import re
import sys
import unicodedata
import xml.etree.ElementTree as ET
from pathlib import Path

GROUPS = [
    "Smileys & Emotion", "People & Body", "Animals & Nature", "Food & Drink",
    "Travel & Places", "Activities", "Objects", "Symbols", "Flags",
]

RELATED = {
    "공부 학습 학교 study studying": "📚 📖 📝 ✏️ 🎓",
    "실험 과학 연구 experiment laboratory lab": "🧪 🔬 🧬 🥼 ⚗️",
    "운동 체육 헬스 exercise workout": "🏃 💪 🏋️ ⚽ 🏀",
    "기분 좋음 행복 즐거움 happy cheerful": "😊 😄 🥰 😆",
    "식물 초록 자연 plant plants": "🌱 🌿 🍀 🌳 🌷",
    "하트 사랑 heart love": "❤️ 💛 💚 💙 💕",
    "펭귄 penguin": "🐧",
    "한국 대한민국 태극기 korea": "🇰🇷",
}

TONES = re.compile(r"[🏻-🏿]")
PRESENTATION = "\ufe0f"


def normalized(value):
    return value.replace(PRESENTATION, "")


def annotations(folder, locale):
    names, keywords = {}, {}
    for kind in ("annotations", "annotationsDerived"):
        for entry in ET.parse(folder / f"cldr48-{kind}-{locale}.xml").iter("annotation"):
            code = normalized(entry.attrib["cp"])
            text = (entry.text or "").strip()
            if text:
                if entry.get("type") == "tts":
                    names[code] = text
                else:
                    keywords[code] = text.split(" | ")
    return names, keywords


def build(folder):
    en, en_tags = annotations(folder, "en")
    ko, ko_tags = annotations(folder, "ko")
    extras = {normalized(emoji): words.split() for words, items in RELATED.items() for emoji in items.split()}
    rows = []
    group = ""
    for line in (folder / "emoji17-test.txt").read_text(encoding="utf-8").splitlines():
        if line.startswith("# group: "):
            group = line.removeprefix("# group: ")
        if "; fully-qualified" not in line or group not in GROUPS:
            continue
        codes, annotation = line.split("#", 1)
        emoji = "".join(chr(int(code, 16)) for code in codes.split(";")[0].split())
        name = annotation.strip().split(" ", 2)[2]
        rows.append((emoji, GROUPS.index(group) + 1, name))

    base = {normalized(emoji): emoji for emoji, _, _ in rows if not TONES.search(emoji)}
    base_names = {name.casefold(): emoji for emoji, _, name in rows if not TONES.search(emoji)}
    variants = {}
    standalone = []
    for emoji, category, name in rows:
        if TONES.search(emoji):
            without_tone = normalized(TONES.sub("", emoji))
            parent = base.get(without_tone) or base_names.get(name.split(":")[0].casefold())
            if parent:
                variants.setdefault(parent, []).append(emoji)
                continue
        key = normalized(emoji)
        label = ko.get(key, en.get(key, name))
        keywords = [label, en.get(key, name), *ko_tags.get(key, []), *en_tags.get(key, []), *extras.get(key, [])]
        search = " ".join(dict.fromkeys(unicodedata.normalize("NFC", tag.lower()) for tag in keywords))
        standalone.append([emoji, category, label, search])

    return [row + [variants.get(row[0], [])] for row in standalone]


if __name__ == "__main__":
    source = Path(sys.argv[1])
    output = Path("assets/emoji")
    output.mkdir(parents=True, exist_ok=True)
    raw = json.dumps(build(source), ensure_ascii=False, separators=(",", ":")).encode()
    (output / "catalog.json.gz").write_bytes(gzip.compress(raw, compresslevel=9, mtime=0))
    (output / "UNICODE-LICENSE.txt").write_bytes((source / "unicode-license.txt").read_bytes())
