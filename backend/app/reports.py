"""Rattil's answers that someone reported (POST /api/v1/rattil/report).

    python -m app.reports        lists them, newest first

Google Play asks that an answer written by AI can be reported from inside the app. A
report is kept under the account it came from, so it goes when the account does.
"""
from datetime import datetime, timezone

from .firebase_admin_setup import get_firestore_client, init_firebase

REASONS = {"wrong": "Wrong about the Quran or Tajweed", "offensive": "Offensive or harmful", "other": "Something else"}


def save(uid: str, question: str, answer: str, reason: str) -> None:
    get_firestore_client().collection("users").document(uid).collection("reports").document().set({
        "createdAt": datetime.now(timezone.utc), "question": question, "answer": answer, "reason": reason})


def main() -> None:
    init_firebase()
    found = [d.to_dict() for d in get_firestore_client().collection_group("reports").stream()]
    for report in sorted(found, key=lambda r: r["createdAt"], reverse=True):
        print(f"{report['createdAt']:%Y-%m-%d %H:%M}  {REASONS.get(report['reason'], report['reason'])}\n"
              f"  Asked:    {report['question']}\n  Answered: {report['answer']}\n")
    print(f"{len(found)} reported")


if __name__ == "__main__":
    main()
