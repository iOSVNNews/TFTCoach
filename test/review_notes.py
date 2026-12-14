"""Audit manually transcribed, completed-session facts offline (no OCR or AI calls).

Optional input: a JSON array with one fact per row. Each field is either a
string or null. 'checked' is a human-verified fact, 'read' is its transcription,
'claim' is an explicit statement from the answer, not advice. Omit names and
other private information. The tool only prints classifications and counts.
"""
from collections import Counter
import json
from pathlib import Path
import sys
import unicodedata

FIELDS = {"checked", "read", "claim"}


def normalize(value):
    if value is None:
        return None
    if not isinstance(value, str):
        raise ValueError("Use strings for confirmed values or null for unknowns")
    return " ".join(unicodedata.normalize("NFC", value).casefold().split()) or None


def assess(entry):
    if not isinstance(entry, dict) or set(entry) != FIELDS:
        raise ValueError("Each row needs exactly: checked, read, claim")
    confirmed, observed, claim = (normalize(entry[k]) for k in ("checked", "read", "claim"))
    if confirmed is None:
        return "unclear", "unverified" if claim else "no_claim"
    recognition = "match" if observed == confirmed else "missing" if observed is None else "mismatch"
    if claim is None:
        return recognition, "no_claim"
    if observed is None:
        return recognition, "no_transcript_support"
    if observed != confirmed:
        return recognition, "repeats_read_error" if claim == observed else "needs_review"
    return recognition, "supported" if claim == observed else "answer_mismatch"


def examples():
    # Synthetic labels, not from a game, a user image or a model run.
    cases = [
        (("Hạng TB 4.28", "HẠNG TB 4.28", "Hạng TB  4.28"), ("match", "supported")),
        (("120", "12O", "12O"), ("mismatch", "repeats_read_error")),
        (("4.28", "4.28", "3.28"), ("match", "answer_mismatch")),
        ((None, "7", "7"), ("unclear", "unverified")),
        (("8", None, "8"), ("missing", "no_transcript_support")),
        (("6", "G", "6"), ("mismatch", "needs_review")),
        (("Tên đội", "Te\u0302n đội", None), ("match", "no_claim")),
        ((None, None, ""), ("unclear", "no_claim")),
    ]
    for values, expected in cases:
        row = dict(zip(("checked", "read", "claim"), values))
        if assess(row) != expected:
            raise AssertionError("Unexpected fixture classification")
        yield row


def main():
    if len(sys.argv) > 2:
        raise ValueError("Usage: python3 test/review_notes.py [local-facts.json]")
    if len(sys.argv) == 1:
        print("SYNTHETIC FIXTURES ONLY. Not a measurement of OCR or AI accuracy.")
        rows = list(examples())
    else:
        rows = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
        if not isinstance(rows, list) or not rows:
            raise ValueError("Expected a nonempty JSON list")
    pairs = [assess(row) for row in rows]
    print("Facts:", len(pairs))
    for i, label in enumerate(("Transcription", "Answer")):
        print(label, dict(sorted(Counter(pair[i] for pair in pairs).items())))


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, UnicodeError):
        sys.exit("Invalid local input. Use a JSON list with checked, read and claim as strings or null.")
