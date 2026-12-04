"""Builds Yomu's downloadable Wiktionary dictionary from a kaikki.org extract.

Usage:
    python3 tool/dictionary/build_wiktionary_pack.py english.jsonl.gz VERSION out/

Get the source from https://kaikki.org/dictionary/English/ (the English
"kaikki.org-dictionary-English.jsonl" extract made by wiktextract; it can be
downloaded gzip-compressed with `curl -H "Accept-Encoding: gzip"`). VERSION
names the edition, e.g. 2026-10 for the extract's month. Writes
out/yomu-dictionary-enwikt-VERSION.sqlite and a gzipped copy, and prints the
sizes and SHA-256 that `DictionaryPack.wiktionary` in
lib/services/dictionary/dictionary_pack.dart must carry.

The definitions are Wiktionary's, under CC BY-SA 4.0 (and the GFDL): the
pack must be published under the same terms, with credit to Wiktionary.

The schema is the one build_pack.py writes, read by
lib/services/dictionary/dictionary_database.dart, plus two columns the
WordNet pack doesn't have:

    entries.etymology   where the word comes from
    synsets.synonyms    synonyms of that meaning, joined with "\\n"

Entries whose meanings only point at another word ("ran": past of run)
become rows in `forms` instead, so looking up "ran" shows "run".
"""

import gzip
import hashlib
import json
import re
import os
import shutil
import sqlite3
import sys

POS = {
    "noun": "noun",
    "verb": "verb",
    "adj": "adjective",
    "adv": "adverb",
    "name": "proper noun",
    "prep": "preposition",
    "pron": "pronoun",
    "conj": "conjunction",
    "intj": "interjection",
    "det": "determiner",
    "article": "article",
    "num": "numeral",
    "particle": "particle",
    "phrase": "phrase",
    "prep_phrase": "prepositional phrase",
    "adv_phrase": "adverbial phrase",
    "proverb": "proverb",
    "prefix": "prefix",
    "suffix": "suffix",
    "infix": "infix",
    "affix": "affix",
    "interfix": "interfix",
    "abbrev": "abbreviation",
    "contraction": "contraction",
    "symbol": "symbol",
    "postp": "postposition",
}

# Usage labels worth showing before a meaning: "(slang, US) ...".
LABELS = {
    "slang": "slang",
    "informal": "informal",
    "colloquial": "colloquial",
    "archaic": "archaic",
    "obsolete": "obsolete",
    "dated": "dated",
    "rare": "rare",
    "vulgar": "vulgar",
    "offensive": "offensive",
    "derogatory": "derogatory",
    "figuratively": "figurative",
    "literary": "literary",
    "formal": "formal",
    "humorous": "humorous",
    "nonstandard": "nonstandard",
    "euphemistic": "euphemistic",
    "Internet": "Internet",
    "US": "US",
    "UK": "UK",
    "British": "UK",
    "Australia": "Australia",
    "Canada": "Canada",
    "Ireland": "Ireland",
    "Scotland": "Scotland",
    "India": "India",
}

MAX_EXAMPLES = 2
MAX_EXAMPLE_CHARS = 200
MAX_ETYMOLOGY_CHARS = 250
MAX_SYNONYMS = 8


def clean_ipa(ipa):
    return ipa.strip().strip("/[]").strip() or None


def pronunciations(entry):
    us = gb = other = None
    for sound in entry.get("sounds", ()):
        ipa = sound.get("ipa")
        if not ipa:
            continue
        tags = set(sound.get("tags", ()))
        if us is None and tags & {"US", "General-American"}:
            us = clean_ipa(ipa)
        elif gb is None and tags & {"UK", "Received-Pronunciation"}:
            gb = clean_ipa(ipa)
        elif other is None:
            other = clean_ipa(ipa)
    return us or other, gb


def shorten(text, limit):
    text = " ".join(text.split())
    if len(text) <= limit:
        return text
    cut = text[:limit].rsplit(" ", 1)[0]
    return cut.rstrip(",;:") + "…"


# Meanings that only say what kind of name a word is ("A surname.", "A male
# given name from Hebrew.") are left out: tens of thousands of them, and
# they tell a reader little. Places and other names stay.
NAME_ONLY = re.compile(
    r"^(an? )?([\w'-]+,? ){0,3}(surname|(male|female|unisex) given name|"
    r"given name)\b",
    re.IGNORECASE,
)


def etymology_text(entry):
    """The prose of an entry's etymology, without the "Etymology tree" box
    wiktextract renders before it as one line per ancestor, ending with
    the word itself ("English microwave")."""
    text = entry.get("etymology_text")
    if not text:
        return None
    lines = text.split("\n")
    if lines[0].strip() == "Etymology tree":
        last = f"English {entry.get('word', '')}".lower()
        ends = [i for i, line in enumerate(lines) if line.strip().lower() == last]
        # Without the word's own line the tree can't be told from the
        # prose; leave the origin out rather than show the tree.
        lines = lines[ends[-1] + 1:] if ends else []
    text = " ".join(" ".join(lines).split())
    return shorten(text, MAX_ETYMOLOGY_CHARS) if text else None


def sense_text(sense, pos):
    glosses = sense.get("glosses") or sense.get("raw_glosses")
    if not glosses:
        return None
    gloss = " ".join(glosses[-1].split())
    if pos == "proper noun" and NAME_ONLY.match(gloss):
        return None
    labels = []
    for tag in sense.get("tags", ()):
        label = LABELS.get(tag)
        if label and label not in labels:
            labels.append(label)
    if labels:
        gloss = f"({', '.join(labels)}) {gloss}"
    return gloss


def examples(sense):
    result = []
    for ex in sense.get("examples", ()):
        if ex.get("type") == "quotation" or ex.get("ref"):
            continue
        text = ex.get("text", "").strip()
        if text and len(text) <= MAX_EXAMPLE_CHARS:
            result.append(" ".join(text.split()))
        if len(result) == MAX_EXAMPLES:
            break
    return result


def synonyms(sense, word):
    result = []
    for syn in sense.get("synonyms", ()):
        w = syn.get("word", "").strip()
        if w and w.lower() != word.lower() and w not in result:
            result.append(w)
        if len(result) == MAX_SYNONYMS:
            break
    return result


def is_pointer(sense):
    """A meaning that only says which word this is a form of."""
    tags = set(sense.get("tags", ()))
    return bool(sense.get("form_of") or sense.get("alt_of")) or bool(
        tags & {"form-of", "alt-of"}
    )


# A meaning that only names the spelling it varies: "Commonwealth and
# Ireland standard spelling of color.", "Non-Oxford British standard
# spelling of organize." Wiktionary marks these with a link, not with
# form_of or alt_of.
SPELLING_OF = re.compile(
    r"^[^.;:()]{0,60}\bspelling of [^.;:()\s]+(?: [^.;:()\s]+){0,3}\.?$"
)


def spelling_target(sense):
    glosses = sense.get("glosses") or ()
    links = sense.get("links") or ()
    if len(glosses) == 1 and links and SPELLING_OF.match(glosses[0].strip()):
        return links[-1][0].strip() or None
    return None


def pointer_target(sense):
    for key in ("form_of", "alt_of"):
        for target in sense.get(key, ()):
            word = target.get("word", "").strip()
            if word:
                return word
    return spelling_target(sense)


def is_abbreviation(word, sense):
    """Acronyms and abbreviations: "FELT" isn't a form of felt."""
    tags = set(sense.get("tags", ()))
    return bool(tags & {"abbreviation", "acronym", "initialism"}) or (
        len(word) > 1 and word.isupper()
    )


def main(src, version, out_dir):
    os.makedirs(out_dir, exist_ok=True)
    db_path = os.path.join(out_dir, f"yomu-dictionary-enwikt-{version}.sqlite")
    stage_path = db_path + ".stage"
    for path in (db_path, stage_path):
        if os.path.exists(path):
            os.remove(path)

    # Read the extract once into a staging table, so the sorted build below
    # streams instead of holding a million entries in memory.
    stage = sqlite3.connect(stage_path)
    stage.executescript(
        """
        PRAGMA journal_mode = OFF;
        PRAGMA synchronous = OFF;
        CREATE TABLE raw(key TEXT, lemma TEXT, pos TEXT, us TEXT, gb TEXT,
          etymology TEXT, senses TEXT);
        CREATE TABLE ptr(form TEXT, target TEXT, pos TEXT);
        """
    )
    seen = 0
    opener = gzip.open if src.endswith(".gz") else open
    with opener(src, "rt", encoding="utf-8") as f:
        for line in f:
            seen += 1
            if seen % 200000 == 0:
                print(f"  read {seen} entries", flush=True)
            entry = json.loads(line)
            if entry.get("lang_code") not in (None, "en"):
                continue
            word = entry.get("word", "").strip()
            pos = POS.get(entry.get("pos"))
            if not word or not pos:
                continue
            senses = []
            for sense in entry.get("senses", ()):
                if "no-gloss" in sense.get("tags", ()):
                    continue
                if is_pointer(sense) or spelling_target(sense):
                    target = pointer_target(sense)
                    if (
                        target
                        and target.lower() != word.lower()
                        and not is_abbreviation(word, sense)
                    ):
                        stage.execute(
                            "INSERT INTO ptr VALUES (?, ?, ?)",
                            (word.lower(), target.lower(), pos),
                        )
                    continue
                gloss = sense_text(sense, pos)
                if gloss:
                    senses.append([gloss, examples(sense), synonyms(sense, word)])
            if not senses:
                continue
            us, gb = pronunciations(entry)
            etymology = etymology_text(entry)
            stage.execute(
                "INSERT INTO raw VALUES (?, ?, ?, ?, ?, ?, ?)",
                (word.lower(), word, pos, us, gb, etymology,
                 json.dumps(senses, ensure_ascii=False)),
            )
    stage.commit()

    db = sqlite3.connect(db_path)
    db.executescript(
        """
        PRAGMA page_size = 4096;
        PRAGMA journal_mode = OFF;
        PRAGMA synchronous = OFF;
        CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT) WITHOUT ROWID;
        CREATE TABLE words(id INTEGER PRIMARY KEY, key TEXT NOT NULL UNIQUE);
        CREATE TABLE entries(
          id INTEGER PRIMARY KEY, word_id INTEGER NOT NULL, lemma TEXT NOT NULL,
          pos TEXT NOT NULL, ipa_us TEXT, ipa_gb TEXT, etymology TEXT);
        CREATE TABLE synsets(id INTEGER PRIMARY KEY, definition TEXT NOT NULL,
          examples TEXT, synonyms TEXT);
        CREATE TABLE senses(entry_id INTEGER NOT NULL, rank INTEGER NOT NULL,
          synset_id INTEGER NOT NULL, PRIMARY KEY(entry_id, rank)) WITHOUT ROWID;
        CREATE TABLE forms(form TEXT NOT NULL, entry_id INTEGER NOT NULL,
          PRIMARY KEY(form, entry_id)) WITHOUT ROWID;
        """
    )

    # Headwords in a stable order, so the same source builds the same file.
    word_id = entry_id = synset_id = 0
    last_key = None
    origins = set()  # the current word's origins already stored
    rows = stage.execute(
        "SELECT key, lemma, pos, us, gb, etymology, senses FROM raw "
        "ORDER BY key, pos, lemma, senses, etymology, us, gb"
    )
    for key, lemma, pos, us, gb, etymology, senses in rows:
        if key != last_key:
            word_id += 1
            last_key = key
            origins = set()
            db.execute("INSERT INTO words VALUES (?, ?)", (word_id, key))
        # Parts of speech often share an origin; the sheet shows it once.
        if etymology in origins:
            etymology = None
        elif etymology:
            origins.add(etymology)
        entry_id += 1
        db.execute(
            "INSERT INTO entries VALUES (?, ?, ?, ?, ?, ?, ?)",
            (entry_id, word_id, lemma, pos, us, gb, etymology),
        )
        for rank, (gloss, exs, syns) in enumerate(json.loads(senses)):
            synset_id += 1
            db.execute(
                "INSERT INTO synsets VALUES (?, ?, ?, ?)",
                (synset_id, gloss, "\n".join(exs) or None, "\n".join(syns) or None),
            )
            db.execute(
                "INSERT INTO senses VALUES (?, ?, ?)", (entry_id, rank, synset_id)
            )
    db.commit()
    stage.close()

    # Word forms point at the base word's entry of the same part of speech,
    # or at all its entries when it has none.
    db.execute("CREATE INDEX entries_word ON entries(word_id)")
    db.execute("ATTACH DATABASE ? AS stage", (stage_path,))
    db.executescript(
        """
        CREATE TEMP TABLE ptrs AS SELECT DISTINCT form, target, pos FROM stage.ptr;
        -- "USA": alternative form of "the United States of America", whose
        -- entry is "United States of America".
        INSERT INTO ptrs SELECT form, substr(target, 5), pos FROM ptrs
          WHERE target LIKE 'the %'
            AND NOT EXISTS (SELECT 1 FROM words WHERE key = ptrs.target);
        """
    )
    link_forms = """
        INSERT OR IGNORE INTO forms
          SELECT p.form, e.id FROM ptrs p
          JOIN words w ON w.key = p.target
          JOIN entries e ON e.word_id = w.id AND e.pos = p.pos;
        INSERT OR IGNORE INTO forms
          SELECT p.form, e.id FROM ptrs p
          JOIN words w ON w.key = p.target
          JOIN entries e ON e.word_id = w.id
          WHERE NOT EXISTS (
            SELECT 1 FROM entries e2 WHERE e2.word_id = w.id AND e2.pos = p.pos);
        """
    db.executescript(link_forms)
    # Forms of forms ("dry-cleans" -> "dry-clean", itself only a spelling of
    # "dryclean"): one step further, to where the target's form leads.
    db.executescript(
        """
        INSERT OR IGNORE INTO forms
          SELECT p.form, f.entry_id FROM ptrs p
          JOIN forms f ON f.form = p.target
          WHERE NOT EXISTS (SELECT 1 FROM words WHERE key = p.target)
            AND NOT EXISTS (SELECT 1 FROM forms f2 WHERE f2.form = p.form);
        """
    )
    db.commit()
    db.execute("DETACH DATABASE stage")
    forms = db.execute("SELECT count(*) FROM forms").fetchone()[0]
    meta = {
        "name": "Wiktionary (English)",
        "version": version,
        "license": "https://creativecommons.org/licenses/by-sa/4.0/",
        "url": "https://en.wiktionary.org/",
        "source": "https://kaikki.org/dictionary/English/",
        "entries": str(entry_id),
    }
    db.executemany("INSERT INTO meta VALUES (?, ?)", meta.items())
    db.commit()
    db.execute("VACUUM")
    db.close()
    os.remove(stage_path)

    gz_path = db_path + ".gz"
    with open(db_path, "rb") as src_f, gzip.GzipFile(
        gz_path, "wb", compresslevel=9, mtime=0
    ) as dst:
        shutil.copyfileobj(src_f, dst)

    digest = hashlib.sha256()
    with open(gz_path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            digest.update(chunk)

    print(f"words:     {word_id}")
    print(f"entries:   {entry_id}")
    print(f"meanings:  {synset_id}")
    print(f"forms:     {forms}")
    print(f"sqlite:    {os.path.getsize(db_path)} bytes  {db_path}")
    print(f"gzip:      {os.path.getsize(gz_path)} bytes  {gz_path}")
    print(f"sha256:    {digest.hexdigest()}")


if __name__ == "__main__":
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    main(sys.argv[1], sys.argv[2], sys.argv[3])
