#!/usr/bin/python3 -I
"""Compares an Archive.json in format 2 with the same archive after format 3
read and wrote it, and says whether anything was lost.

    Scripts/compare-formats.py BEFORE.json AFTER.json

Prints counts and PASS/FAIL lines only, never the contents of a record: it is
meant to be run on a copy of a real library. Exits 1 if a check fails.

What format 3 changes (DECISIONS п. 10): `patient` becomes `people[0]`; every
record gets `personID`, `state` = confirmed and `source` = human; every
document gets `personIDs`; lab tables become `observations` and a converted
table's note becomes a note of the record. Everything else must be identical.
"""
import json
import sys

NEW_EVENT_KEYS = {"personID", "state", "source", "originalLanguage", "transcript", "observations"}

failures = 0


def check(label, condition):
    global failures
    print(("  PASS  " if condition else "  FAIL  ") + label)
    if not condition:
        failures += 1


def blank(row):
    return not any((cell or "").strip() for cell in row.get("cells", []))


def main(before_path, after_path):
    with open(before_path, encoding="utf-8") as f:
        old = json.load(f)
    with open(after_path, encoding="utf-8") as f:
        new = json.load(f)

    print(f"before: format {old.get('formatVersion')}, after: format {new.get('formatVersion')}")
    check("after is format 3", new.get("formatVersion") == 3)
    check("no patient key after", "patient" not in new)

    people = new.get("people", [])
    check("one person, the old patient, unchanged", len(people) == 1 and people[0] == old.get("patient"))
    owner = people[0]["id"] if people else None

    for key in ("doctors", "facilities", "tags", "firstAidKit", "archiveID", "createdAt"):
        check(f"{key} unchanged", old.get(key) == new.get(key))

    old_docs = {d["id"]: d for d in old.get("documents", [])}
    new_docs = {d["id"]: d for d in new.get("documents", [])}
    print(f"documents: {len(old_docs)} -> {len(new_docs)}")
    check("same documents", old_docs.keys() == new_docs.keys())
    check("every document is the person's", all(d.get("personIDs") == [owner] for d in new_docs.values()))
    check("documents otherwise unchanged", all(
        {k: v for k, v in new_docs[i].items() if k != "personIDs"} == old_docs[i] for i in old_docs if i in new_docs))

    old_events = {e["id"]: e for e in old.get("events", [])}
    new_events = {e["id"]: e for e in new.get("events", [])}
    print(f"records: {len(old_events)} -> {len(new_events)}")
    check("same records", old_events.keys() == new_events.keys())
    check("every record is the person's", all(e.get("personID") == owner for e in new_events.values()))
    check("every record is confirmed", all(e.get("state") == "confirmed" for e in new_events.values()))
    check("every record was made by hand", all(e.get("source") == {"kind": "human"} for e in new_events.values()))

    old_tables = old_rows = old_blank_converted = old_abnormal = 0
    new_tables = new_rows = observations = new_abnormal = 0
    converted = converted_notes = 0
    unchanged = rows_kept = notes_kept = True

    for event_id, before in old_events.items():
        after = new_events.get(event_id)
        if after is None:
            continue
        rest_before = {k: v for k, v in before.items() if k not in ("tables", "notes")}
        rest_after = {k: v for k, v in after.items() if k not in NEW_EVENT_KEYS | {"tables", "notes"}}
        unchanged &= rest_before == rest_after

        kept = {t["id"]: t for t in after.get("tables", [])}
        obs = {o["id"]: o for o in after.get("observations", [])}
        observations += len(obs)
        new_abnormal += sum(1 for o in obs.values() if o.get("isAbnormal"))
        new_tables += len(kept)

        added_notes = []
        for table in before.get("tables", []):
            old_tables += 1
            rows = table.get("rows", [])
            old_rows += len(rows)
            old_abnormal += sum(1 for r in rows if r.get("isAbnormal"))
            if table["id"] in kept:
                rows_kept &= kept[table["id"]] == table
                continue
            converted += 1
            if (table.get("note") or "").strip():
                converted_notes += 1
                added_notes.append(table["note"].strip())
            for row in rows:
                if blank(row):
                    old_blank_converted += 1
                    continue
                o = obs.get(row["id"])
                # Each non-blank row is an observation with the same id, the
                # same abnormal mark and every non-empty cell among its fields.
                fields = {str(v).strip() for v in (o or {}).values() if isinstance(v, str)}
                cells = {c.strip() for c in row.get("cells", []) if (c or "").strip()}
                rows_kept &= o is not None and o.get("isAbnormal", False) == row.get("isAbnormal", False) and cells <= fields

        for table in kept.values():
            new_rows += len(table.get("rows", []))
            new_abnormal += sum(1 for r in table.get("rows", []) if r.get("isAbnormal"))

        notes_before, notes_after = before.get("notes", []), after.get("notes", [])
        notes_kept &= notes_after[: len(notes_before)] == notes_before
        notes_kept &= [n.get("body", "").strip() for n in notes_after[len(notes_before):]] == added_notes

    print(f"tables: {old_tables} -> {new_tables} kept, {converted} converted")
    print(f"table rows: {old_rows} -> {observations} observations + {new_rows} rows "
          f"({old_blank_converted} blank rows of converted tables dropped)")
    print(f"abnormal marks: {old_abnormal} -> {new_abnormal}")
    check("records otherwise unchanged", unchanged)
    check("every row is an observation or still a row", observations + new_rows + old_blank_converted == old_rows)
    check("rows carried over cell for cell", rows_kept)
    check("abnormal marks kept", old_abnormal == new_abnormal)
    check(f"notes kept, plus {converted_notes} from converted tables", notes_kept)

    print("")
    print("all checks passed" if failures == 0 else f"{failures} check(s) failed")
    return 0 if failures == 0 else 1


if __name__ == "__main__":
    if len(sys.argv) != 3:
        print(__doc__)
        sys.exit(2)
    sys.exit(main(sys.argv[1], sys.argv[2]))
