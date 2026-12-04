"""Builds Yomu's downloadable English dictionary from Open English WordNet.

Usage:
    python3 tool/dictionary/build_pack.py english-wordnet-2025.xml.gz out/

Get the source from https://en-word.net/downloads (the WN-LMF "xml.gz"
file, not the "plus" edition). Writes out/yomu-dictionary-en-<version>.sqlite
and a gzipped copy, and prints the size and SHA-256 that
`DictionaryPack.english` in lib/services/dictionary/dictionary_pack.dart
must carry. Upload the .gz to the GitHub release named there.

The schema is read by lib/services/dictionary/dictionary_database.dart:

    words(id, key)              lowercased headword, unique
    entries(id, word_id, lemma, pos, ipa_us, ipa_gb)
    senses(entry_id, rank, synset_id)
    synsets(id, definition, examples)   examples joined with "\n"
    forms(form, entry_id)       irregular inflections, e.g. "mice" -> mouse
    meta(key, value)
"""

import gzip
import hashlib
import os
import shutil
import sqlite3
import sys
import xml.etree.ElementTree as ET

# Satellite adjectives ("s") read as plain adjectives.
POS = {"n": "n", "v": "v", "a": "a", "s": "a", "r": "r"}


def main(src, out_dir):
    os.makedirs(out_dir, exist_ok=True)
    opener = gzip.open if src.endswith(".gz") else open

    entries = []  # (lemma, pos, ipa_us, ipa_gb, [synset ids], [forms])
    synsets = {}  # xml id -> (definition, [examples])
    meta = {}

    with opener(src, "rb") as f:
        for _, el in ET.iterparse(f, events=("end",)):
            tag = el.tag
            if tag == "LexicalEntry":
                lemma_el = el.find("Lemma")
                lemma = lemma_el.get("writtenForm")
                pos = POS[lemma_el.get("partOfSpeech")]
                ipa = {}
                for p in lemma_el.findall("Pronunciation"):
                    ipa.setdefault(p.get("variety") or "", (p.text or "").strip())
                us = ipa.get("US") or ipa.get("")
                gb = ipa.get("GB")
                senses = [s.get("synset") for s in el.findall("Sense")]
                forms = [fm.get("writtenForm") for fm in el.findall("Form")]
                entries.append((lemma, pos, us, gb, senses, forms))
                el.clear()
            elif tag == "Synset":
                definition = el.findtext("Definition") or ""
                examples = [(e.text or "").strip() for e in el.findall("Example")]
                synsets[el.get("id")] = (definition.strip(), [e for e in examples if e])
                el.clear()
            elif tag == "Lexicon":
                meta.update(
                    name=el.get("label"),
                    version=el.get("version"),
                    license=el.get("license"),
                    url=el.get("url"),
                )

    version = meta["version"]
    db_path = os.path.join(out_dir, f"yomu-dictionary-en-{version}.sqlite")
    if os.path.exists(db_path):
        os.remove(db_path)
    db = sqlite3.connect(db_path)
    db.executescript(
        """
        PRAGMA page_size = 4096;
        CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT) WITHOUT ROWID;
        CREATE TABLE words(id INTEGER PRIMARY KEY, key TEXT NOT NULL UNIQUE);
        CREATE TABLE entries(
          id INTEGER PRIMARY KEY, word_id INTEGER NOT NULL, lemma TEXT NOT NULL,
          pos TEXT NOT NULL, ipa_us TEXT, ipa_gb TEXT);
        CREATE TABLE synsets(id INTEGER PRIMARY KEY, definition TEXT NOT NULL,
          examples TEXT);
        CREATE TABLE senses(entry_id INTEGER NOT NULL, rank INTEGER NOT NULL,
          synset_id INTEGER NOT NULL, PRIMARY KEY(entry_id, rank)) WITHOUT ROWID;
        CREATE TABLE forms(form TEXT NOT NULL, entry_id INTEGER NOT NULL,
          PRIMARY KEY(form, entry_id)) WITHOUT ROWID;
        """
    )

    synset_ids = {}
    for i, (xml_id, (definition, examples)) in enumerate(synsets.items(), 1):
        synset_ids[xml_id] = i
        db.execute(
            "INSERT INTO synsets VALUES (?, ?, ?)",
            (i, definition, "\n".join(examples) or None),
        )

    word_ids = {}
    # Headwords in a stable order, so the same source builds the same file.
    entries.sort(key=lambda e: (e[0].lower(), e[1], e[0]))
    for entry_id, (lemma, pos, us, gb, senses, forms) in enumerate(entries, 1):
        key = lemma.lower()
        word_id = word_ids.get(key)
        if word_id is None:
            word_id = word_ids[key] = len(word_ids) + 1
            db.execute("INSERT INTO words VALUES (?, ?)", (word_id, key))
        db.execute(
            "INSERT INTO entries VALUES (?, ?, ?, ?, ?, ?)",
            (entry_id, word_id, lemma, pos, us, gb),
        )
        for rank, synset in enumerate(senses):
            db.execute(
                "INSERT OR IGNORE INTO senses VALUES (?, ?, ?)",
                (entry_id, rank, synset_ids[synset]),
            )
        for form in set(forms):
            db.execute(
                "INSERT OR IGNORE INTO forms VALUES (?, ?)", (form.lower(), entry_id)
            )

    meta["entries"] = str(len(entries))
    db.executemany("INSERT INTO meta VALUES (?, ?)", meta.items())
    db.executescript(
        """
        CREATE INDEX entries_word ON entries(word_id);
        CREATE INDEX senses_synset ON senses(synset_id);
        """
    )
    db.commit()
    db.execute("VACUUM")
    db.close()

    gz_path = db_path + ".gz"
    with open(db_path, "rb") as src_f, gzip.GzipFile(
        gz_path, "wb", compresslevel=9, mtime=0
    ) as dst:
        shutil.copyfileobj(src_f, dst)

    digest = hashlib.sha256()
    with open(gz_path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            digest.update(chunk)

    print(f"words:     {len(word_ids)}")
    print(f"entries:   {len(entries)}")
    print(f"synsets:   {len(synsets)}")
    print(f"sqlite:    {os.path.getsize(db_path)} bytes  {db_path}")
    print(f"gzip:      {os.path.getsize(gz_path)} bytes  {gz_path}")
    print(f"sha256:    {digest.hexdigest()}")


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    main(sys.argv[1], sys.argv[2])
