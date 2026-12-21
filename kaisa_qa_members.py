#!/usr/bin/env python3
"""Provision dedicated KAISA QA fixtures. Run locally with Python 3.
Uses the Supabase Auth Admin API and Data API. Does not delete records.
"""
import getpass
import json
import random
import sys
import time
from datetime import datetime, timedelta, timezone
from urllib.error import HTTPError, URLError
from urllib.parse import urlencode
from urllib.request import Request, urlopen

URL = "https://otcqubquogwdedycaval.supabase.co"
ORG = "2a737cba-47c9-43fc-96e0-4d417a260cb7"
ORG_NAME = "KAISA QA Organization"
MARKER = "kaisa_qa_members_v1"
EVENTS = ["[QA] Cavite Coastal Clean-Up",
          "[QA] Community Digital Literacy Workshop",
          "[QA] Youth Volunteer Orientation"]
FIRST = ["Ana", "Ben", "Carla", "Dario", "Elena", "Felix", "Grace", "Hugo", "Iris", "Jules"]
LAST = ["Alon", "Bayan", "Cruz", "Dizon", "Estrella", "Flores", "Garcia", "Harana", "Isla", "Javier"]


def main():
    print("Target: KAISA hosted project / KAISA QA Organization")
    print("Creates 100 QA users, memberships, registrations and sample feedback.")
    print("The first QA user is an organization Admin for attendance recording.")
    print("QA activity will affect this organization's live analytics and may generate notifications.")
    if input("Type CREATE KAISA QA to proceed: ").strip() != "CREATE KAISA QA":
        return
    key = getpass.getpass("Supabase legacy service_role key (hidden): ").strip()
    password = getpass.getpass("Shared QA password (12+ characters, hidden): ")
    if not key or len(password) < 12:
        raise SystemExit("A service_role key and a password of 12+ characters are required.")
    if password != getpass.getpass("Confirm QA password (hidden): "):
        raise SystemExit("Passwords do not match.")

    def call(path, method="GET", body=None, prefer=None):
        headers = {"apikey": key, "Authorization": "Bearer " + key,
                   "Content-Type": "application/json"}
        if prefer:
            headers["Prefer"] = prefer
        req = Request(URL + path, method=method, headers=headers,
                      data=json.dumps(body).encode() if body is not None else None)
        try:
            with urlopen(req, timeout=60) as response:
                data = response.read()
                return json.loads(data) if data else None
        except HTTPError as exc:
            raise RuntimeError(f"{method} {path.split('?')[0]} returned HTTP {exc.code}") from None
        except URLError:
            raise RuntimeError("Network request failed; verify state before retrying.") from None

    def select(table, **params):
        return call("/rest/v1/" + table + "?" + urlencode(params))

    def insert_missing(table, rows, conflict):
        if rows:
            call("/rest/v1/" + table + "?" + urlencode({"on_conflict": conflict}),
                 "POST", rows, "resolution=ignore-duplicates,return=minimal")

    org = select("kaisa_organizations", id="eq." + ORG, select="id,name")
    if len(org) != 1 or org[0]["name"] != ORG_NAME:
        raise SystemExit("Organization does not match. No changes made.")
    events = []
    for title in EVENTS:
        rows = select("kaisa_events", organization_name="eq." + ORG_NAME,
                      title="eq." + title, select="id,title,status,ends_at,capacity")
        if len(rows) != 1 or rows[0]["status"] != "published":
            raise SystemExit("Expected one published QA event for each title. No changes made.")
        if datetime.fromisoformat(rows[0]["ends_at"].replace("Z", "+00:00")) > datetime.now(timezone.utc):
            raise SystemExit("QA event has not ended. No changes made.")
        events.append(rows[0])
    # Read all Auth users to detect collisions. Never adopt an unmarked account.
    users = {}
    page = 1
    while True:
        batch = call("/auth/v1/admin/users?" + urlencode({"page": page, "per_page": 100})).get("users", [])
        users.update({u["email"].lower(): u for u in batch if u.get("email")})
        if len(batch) < 100:
            break
        page += 1
    for i in range(1, 101):
        email = f"kaisa.qa.member{i:03d}@example.com"
        old = users.get(email)
        if old and (old.get("app_metadata") or {}).get(MARKER) != str(i):
            raise SystemExit(f"Email collision at QA member {i}; no changes made.")
        if old and (old.get("app_metadata") or {}).get("is_super_admin"):
            raise SystemExit("Unexpected privileged account. No changes made.")

    ids = []
    stamp = datetime.now(timezone.utc).isoformat()
    for i in range(1, 101):
        email = f"kaisa.qa.member{i:03d}@example.com"
        first, last = FIRST[(i-1) % 10], LAST[(i-1) // 10]
        name = first + " " + last
        user = users.get(email)
        if not user:
            user = call("/auth/v1/admin/users", "POST", {
                "email": email, "password": password, "email_confirm": True,
                "app_metadata": {MARKER: str(i)},
                "user_metadata": {"full_name": name, "first_name": first, "last_name": last}
            })
        uid = user.get("id")
        if not uid:
            raise RuntimeError("Auth creation did not return an ID.")
        # Preserve existing rows on reruns. The profile trigger owns resident_tier.
        insert_missing("resident_profiles", [{
            "user_id": uid, "full_name": name, "first_name": first, "last_name": last,
            "birth_date": f"{1985 + (i % 18)}-{1 + i % 12:02d}-{1 + i % 27:02d}",
            "gender": "Prefer not to say", "barangay": f"Barangay {1 + i % 40}",
            "city_municipality": "Cavite City", "province": "Cavite",
            "profile_completed": True, "interests": ["Community volunteering"]
        }], "user_id")
        ent = select("kaisa_entitlements", user_id="eq." + uid, select="tier,is_super_admin")
        if ent and ent[0]["is_super_admin"]:
            raise RuntimeError("Unexpected super administrator entitlement; stopped.")
        if ent and ent[0]["tier"] != 2:
            call("/rest/v1/kaisa_entitlements?" + urlencode({"user_id": "eq." + uid, "is_super_admin": "is.false"}),
                 "PATCH", {"tier": 2, "approved_at": stamp}, "return=minimal")
        elif not ent:
            insert_missing("kaisa_entitlements", [{"user_id": uid, "tier": 2,
                "is_super_admin": False, "approved_at": stamp}], "user_id")
        insert_missing("kaisa_organization_memberships", [{
            "organization_id": ORG, "user_id": uid, "role": "Admin" if i == 1 else "Member",
            "status": "approved", "reviewed_at": stamp,
            "application_statement": "QA fixture for organization workflow testing."
        }], "organization_id,user_id")
        ids.append(uid)
        if i % 20 == 0:
            print(f"Provisioned or reused {i}/100 QA accounts.", flush=True)
        time.sleep(0.15)

    # Use only explicitly QA-labelled completed events. Keep capacity in mind.
    rng = random.Random(20261221)
    for index, event in enumerate(events):
        existing = select("kaisa_event_registrations", event_id="eq." + event["id"],
                          select="user_id,status")
        existing_ids = {r["user_id"] for r in existing}
        candidates = [uid for uid in ids if uid not in existing_ids]
        rng.shuffle(candidates)
        occupied = sum(r["status"] != "cancelled" for r in existing)
        existing_qa = sum(r["user_id"] in ids and r["status"] != "cancelled" for r in existing)
        target_remaining = max(0, [55, 35, 65][index] - existing_qa)
        count = min(max(0, event["capacity"] - occupied), target_remaining, len(candidates))
        chosen = candidates[:count]
        end = datetime.fromisoformat(event["ends_at"].replace("Z", "+00:00"))
        # Registration before event completion. No checkout fields are written.
        insert_missing("kaisa_event_registrations", [{
            "event_id": event["id"], "user_id": uid, "status": "registered",
            "registered_at": (end - timedelta(days=2)).isoformat()
        } for uid in chosen], "event_id,user_id")
        # On rerun, complete any previously inserted QA registrations as well.
        regs = select("kaisa_event_registrations", event_id="eq." + event["id"],
                      select="user_id,status")
        qa_regs = [r["user_id"] for r in regs if r["user_id"] in ids and r["status"] != "cancelled"]
        qa_regs.sort()
        # Stable sample and timestamps for repeatability.
        random.Random(900 + index).shuffle(qa_regs)
        attended = qa_regs[:round(len(qa_regs) * [0.78, 0.86, 0.69][index])]
        insert_missing("kaisa_event_attendance", [{
            "event_id": event["id"], "user_id": uid, "checked_in_by": ids[0],
            "checked_in_at": (end - timedelta(hours=1) + timedelta(seconds=n)).isoformat()
        } for n, uid in enumerate(attended)], "event_id,user_id")
        comments = ["The instructions were clear and the session was well organized.",
                    "The activity was useful. More time for questions would help.",
                    "Good coordination and a welcoming team.",
                    "The venue guidance could be clearer next time."]
        insert_missing("kaisa_event_feedback", [{
            "event_id": event["id"], "user_id": uid,
            "rating": rng.choice([3, 4, 4, 5, 5]), "feedback": rng.choice(comments),
            "created_at": (end + timedelta(hours=2, seconds=n)).isoformat()
        } for n, uid in enumerate(attended[:max(1, len(attended)//2)])],
            "event_id,user_id")
    insert_missing("kaisa_organization_feedback", [{
        "organization_id": ORG, "user_id": uid, "rating": rng.choice([3, 4, 4, 5]),
        "comment": rng.choice(["The team communicated clearly.", "Helpful community activities.",
                                "Good coordination throughout the activity."])
    } for uid in ids[1:36]], "organization_id,user_id")
    members = select("kaisa_organization_memberships", organization_id="eq." + ORG,
                     status="eq.approved", select="user_id")
    print("Verified QA approved memberships:", sum(r["user_id"] in ids for r in members))
    for event in events:
        regs = select("kaisa_event_registrations", event_id="eq." + event["id"], select="user_id,status")
        att = select("kaisa_event_attendance", event_id="eq." + event["id"], select="user_id")
        print(event["title"], "registrations:", len(regs), "attendance:", len(att))
    print("Done. Existing non-QA records were not intentionally changed.")
    print("Use kaisa.qa.member001@example.com with the password you entered for QA admin access.")


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, ValueError, KeyboardInterrupt) as exc:
        print("Stopped:", str(exc), file=sys.stderr)
        print("Some QA records may already exist. Resolve the error and rerun to resume.", file=sys.stderr)
        sys.exit(1)
