#!/usr/bin/env python3
"""Convert an Airtable "Items" CSV export into a Baselit backup .zip.

Usage:
  airtable_to_baselit.py CSV [--out DIR] [--download]

Without --download it is a dry run that only prints counts and writes
baselit_backup.json (no photos). With --download it also fetches each photo
from the Airtable attachment URLs in the CSV (these URLs expire!) and zips
everything so Settings > Import Backup can read it.
"""
import argparse, csv, json, os, random, re, shutil, sys, urllib.request, uuid, zipfile
from datetime import datetime, timezone

NOW = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
HERE = os.path.dirname(os.path.abspath(__file__))
SWIFT = os.path.join(HERE, "..", "Baselit", "Services", "IdentifierGenerator.swift")


def word_lists():
    src = open(SWIFT, encoding="utf-8").read()
    def grab(name):
        m = re.search(r"private static let %s = \[(.*?)\]" % name, src, re.S)
        return re.findall(r'"([^"]+)"', m.group(1))
    return grab("adjectives"), grab("nouns")


ADJ, NOUN = word_lists()
used_ids = set()


def new_identifier():
    while True:
        i = f"{random.choice(ADJ)} {random.choice(NOUN)}"
        if i not in used_ids:
            used_ids.add(i)
            return i


def clean(s):
    return (s or "").strip().strip('"').strip()


def key(s):
    return re.sub(r"\s+", " ", clean(s).replace("’", "'").replace("‘", "'")).lower()


PHOTO_RE = re.compile(r"(.+?) \((https://[^)]+)\)(?:,|$)")


def photos_of(cell):
    return [(n.strip().lstrip(",").strip(), u) for n, u in PHOTO_RE.findall(cell or "")]


def notes_for(r, extra=()):
    parts = []
    if clean(r["Notes"]): parts.append(clean(r["Notes"]))
    if clean(r["Tags"]): parts.append("Tags: " + clean(r["Tags"]).rstrip(","))
    if clean(r["Location"]): parts.append("Location: " + clean(r["Location"]))
    if clean(r["Category"]) and clean(r["Category"]) != "Container": parts.append("Category: " + clean(r["Category"]))
    if clean(r["Belongs to"]): parts.append("Belongs to: " + clean(r["Belongs to"]))
    if clean(r["Status"]): parts.append("Status: " + clean(r["Status"]))
    parts.extend(extra)
    return "\n".join(parts) or None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("csv")
    ap.add_argument("--out", default=os.path.expanduser("~/Downloads/baselit_import"))
    ap.add_argument("--download", action="store_true")
    a = ap.parse_args()

    rows = [r for r in csv.DictReader(open(a.csv, encoding="utf-8-sig")) if any(r.values())]
    by_key = {key(r["Name"]): r for r in rows}

    # Resolve a Containers cell to a row (handles the one cell that contains commas).
    def container_row(cell):
        k = key(cell)
        if not k: return None
        if k in by_key: return by_key[k]
        starts = [n for n in by_key if k.startswith(n)]
        return by_key[max(starts, key=len)] if starts else None

    parent_of = {}
    for r in rows:
        c = container_row(r["Containers"])
        if c is not None and key(c["Name"]) != key(r["Name"]):  # ignore self-links
            parent_of[key(r["Name"])] = c
    container_keys = {key(r["Name"]) for r in rows if clean(r["Category"]) == "Container"}
    container_keys |= {key(p["Name"]) for p in parent_of.values()}

    houses = {}
    def house_id(name):
        name = clean(name)
        if not name: return None
        return houses.setdefault(name, str(uuid.uuid4()).upper())

    ids = {key(r["Name"]): str(uuid.uuid4()).upper() for r in rows}
    containers, items, photos, to_download = [], [], [], []

    def add_photos(r, kind, owner_id):
        for n, (fname, url) in enumerate(photos_of(r["Pictures"])):
            pid = str(uuid.uuid4()).upper()
            d = {"exportID": pid, "filename": f"photo_{pid}.jpg", "caption": None,
                 "createdAt": NOW, "sortOrder": n,
                 "houseExportID": None, "locationExportID": None,
                 "containerExportID": None, "itemExportID": None}
            d[kind] = owner_id
            photos.append(d); to_download.append((pid, url))

    for r in rows:
        k, eid = key(r["Name"]), ids[key(r["Name"])]
        if k in container_keys:
            size = clean(r["Box size"])
            ctype = size.split(":")[0] if size and "unknown" not in size.lower() else None
            extra = [f"Size: {size}"] if size and size != ctype else []
            parent = parent_of.get(k)
            containers.append({
                "exportID": eid, "name": clean(r["Name"]), "containerType": ctype,
                "notes": notes_for(r, extra), "identifier": new_identifier(),
                "createdAt": NOW, "updatedAt": NOW, "lastLabelPrintedAt": None,
                "parentContainerExportID": ids[key(parent["Name"])] if parent else None,
                "locationExportID": None, "houseExportID": house_id(r["House"])})
            add_photos(r, "containerExportID", eid)
        else:
            parent = parent_of.get(k)
            items.append({
                "exportID": eid, "name": clean(r["Name"]), "itemDescription": None,
                "quantity": 1, "brand": None, "model": None, "condition": None,
                "notes": notes_for(r), "identifier": new_identifier(),
                "createdAt": NOW, "updatedAt": NOW, "lastLabelPrintedAt": None,
                "containerExportID": ids[key(parent["Name"])] if parent else None,
                "locationExportID": None,
                "houseExportID": None if parent else house_id(r["House"]),
                "tagExportIDs": []})
            add_photos(r, "itemExportID", eid)

    manifest = {"version": 1, "exportDate": NOW, "includesPhotos": a.download,
                "houses": [{"exportID": i, "name": n, "address": None, "notes": None,
                            "createdAt": NOW, "updatedAt": NOW} for n, i in houses.items()],
                "locations": [], "containers": containers, "items": items, "tags": [],
                "photos": photos if a.download else [], "homeLocations": []}

    print(f"houses {len(houses)}: {', '.join(houses)}")
    print(f"containers {len(containers)}  items {len(items)}  photos {len(to_download)}")
    print("containers with no house:", sum(1 for c in containers if not c["houseExportID"] and not c["parentContainerExportID"]))
    print("items with no container or house:", sum(1 for i in items if not i["containerExportID"] and not i["houseExportID"]))

    shutil.rmtree(a.out, ignore_errors=True)
    os.makedirs(os.path.join(a.out, "photos"))
    if a.download:
        ok = 0
        for pid, url in to_download:
            try:
                with urllib.request.urlopen(url, timeout=60) as f, \
                     open(os.path.join(a.out, "photos", f"photo_{pid}.jpg"), "wb") as o:
                    shutil.copyfileobj(f, o)
                ok += 1
            except Exception as e:
                print("failed:", url[:60], e, file=sys.stderr)
        print(f"downloaded {ok}/{len(to_download)} photos")
    with open(os.path.join(a.out, "baselit_backup.json"), "w", encoding="utf-8") as f:
        json.dump(manifest, f, indent=2, ensure_ascii=False)
    if a.download:
        zp = a.out.rstrip("/") + ".zip"
        with zipfile.ZipFile(zp, "w", zipfile.ZIP_DEFLATED) as z:
            for root, _, files in os.walk(a.out):
                for fn in files:
                    p = os.path.join(root, fn)
                    z.write(p, os.path.relpath(p, a.out))
        print("wrote", zp)


if __name__ == "__main__":
    main()
