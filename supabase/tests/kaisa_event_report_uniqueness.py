"""Run against a disposable local kaisa_event_report_test DB before migration."""

import argparse
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import subprocess
import time
from uuid import uuid4


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--psql", default="psql")
    parser.add_argument("--port", type=int, default=54322)
    args = parser.parse_args()
    command = [
        args.psql, "-X", "-h", "127.0.0.1", "-p", str(args.port),
        "-U", "postgres", "-d", "kaisa_event_report_test", "-Atq",
        "-v", "ON_ERROR_STOP=1", "-v", "VERBOSITY=verbose",
    ]

    def sql(query, error=None):
        result = subprocess.run(
            [*command, "-f", "-"], input=query, capture_output=True, text=True, timeout=20
        )
        if error is None:
            assert result.returncode == 0, result.stderr
        else:
            assert result.returncode != 0 and error in result.stderr, result.stderr
        return result.stdout.strip()

    def as_resident(user, query):
        return (
            "SET ROLE authenticated; "
            f"SET request.jwt.claim.sub = '{user}'; "
            f"SET request.jwt.claims = '{{\"sub\":\"{user}\",\"role\":\"authenticated\"}}'; "
            + query
        )

    def report(event, category="Safety concerns"):
        return (
            "INSERT INTO public.kaisa_event_private_reports "
            "(event_id, category, explanation) "
            f"VALUES ('{event}', '{category}', 'Test report explanation.');"
        )

    def status(event):
        return f"SELECT public.kaisa_event_private_report_status('{event}');"

    first, second, tier_one, ops, event_a, event_b, race_event, legacy_event = (
        uuid4() for _ in range(8)
    )
    assert sql("SELECT to_regclass('kaisa_monitoring_private.event_report_claims')") == ""
    sql(f"""
        INSERT INTO auth.users (id) VALUES ('{first}'), ('{second}'), ('{tier_one}');
        INSERT INTO auth.users (id, raw_app_meta_data)
        VALUES ('{ops}', '{{"kaisa_lgu_role":"lgu_operations_admin","is_super_admin":true}}');
        INSERT INTO public.kaisa_entitlements (user_id, tier)
        VALUES ('{first}', 2), ('{second}', 2), ('{tier_one}', 1)
        ON CONFLICT (user_id) DO UPDATE SET tier = excluded.tier;
        INSERT INTO public.kaisa_events
          (id, title, organization_name, location, starts_at, ends_at, capacity, status)
        SELECT id, 'Report test event', 'Test organization', 'Test venue',
          now(), now() + interval '1 day', 10, 'published'
        FROM unnest(ARRAY['{event_a}', '{event_b}', '{race_event}', '{legacy_event}']::uuid[]) id;
    """)
    sql(as_resident(first, report(legacy_event) + report(legacy_event, "Other")))
    migration = Path(__file__).resolve().parents[1] / "migrations" / (
        "20261217090000_kaisa_event_report_uniqueness.sql"
    )
    subprocess.run([*command, "-f", str(migration)], check=True, timeout=20)

    assert sql(as_resident(first, status(legacy_event))) == "reported"
    sql(as_resident(first, report(legacy_event)), "KAR01")
    assert sql(as_resident(first, status(event_a))) == "eligible"
    sql(as_resident(first, report(event_a)))
    assert sql(as_resident(first, status(event_a))) == "reported"
    sql(as_resident(first, report(event_a, "Other")), "KAR01")
    sql(as_resident(second, report(event_a)))
    sql(as_resident(first, report(event_b)))
    assert sql(as_resident(tier_one, status(event_a))) == "ineligible"
    sql(as_resident(tier_one, report(event_a)), "42501")
    assert sql(as_resident(first, "SELECT count(*) FROM public.kaisa_event_private_reports;")) == "0"

    with subprocess.Popen(
        command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True
    ) as winner, ThreadPoolExecutor(max_workers=1) as workers:
        try:
            winner.stdin.write("BEGIN;\n" + as_resident(first, report(race_event)) +
                               "\n\\echo inserted\n")
            winner.stdin.flush()
            assert winner.stdout.readline().strip() == "inserted"
            application = f"report-race-{race_event}"
            contender = workers.submit(
                sql,
                as_resident(first, f"SET application_name = '{application}'; "
                            + report(race_event, "Other")),
                "KAR01",
            )
            deadline = time.monotonic() + 8
            while sql(f"""
                SELECT count(*) FROM pg_stat_activity
                WHERE application_name = '{application}' AND wait_event_type = 'Lock';
            """) != "1":
                assert time.monotonic() < deadline and not contender.done(), (
                    "Concurrent report did not wait for the first transaction"
                )
                time.sleep(0.05)
            winner.stdin.write("COMMIT;\n\\q\n")
            winner.stdin.flush()
            assert winner.wait(timeout=10) == 0
            contender.result()
        finally:
            if winner.poll() is None:
                winner.terminate()

    assert sql(f"SELECT count(*) FROM public.kaisa_event_private_reports "
               f"WHERE event_id = '{race_event}';") == "1"
    assert sql(as_resident(ops, f"""
        SELECT count(*) || ':' || count(*) FILTER (
          WHERE (entry->>'historical_duplicate')::boolean
        )
        FROM jsonb_array_elements(public.kaisa_operations_moderation_queue()) entry
        WHERE entry->>'event_id' = '{legacy_event}';
    """)) == "2:1"
    print("Event report uniqueness, authorization, concurrency and legacy queue tests passed.")


if __name__ == "__main__":
    main()
