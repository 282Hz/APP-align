"""Keep recent builds and prune disposable GitHub Actions data."""
import datetime as dt
import json
import os
import re
import urllib.error
import urllib.request
from pathlib import Path

KEEP_BUILDS = 3
KEEP_RUNS = 3
FAILED_OUTCOMES = {"failure", "cancelled", "timed_out", "startup_failure", "action_required"}
PROTECTED = re.compile(
    r"signing|keystore|certificat|recovery|backup|secret|credential|identity|provision|"
    r"release|publish|deploy|production|baseline|migration|toolchain|keep|permanent",
    re.IGNORECASE,
)


def age(timestamp, now):
    return now - dt.datetime.fromisoformat(timestamp.replace("Z", "+00:00"))


def newest(items):
    return sorted(items, key=lambda item: (item["created_at"], item["id"]), reverse=True)


def plan(artifacts, runs, policy, now):
    """Return individual artifact IDs and artifact-free workflow run IDs."""
    builds = set(policy["builds"])
    diagnostics = set(policy["diagnostics"])
    live = [item for item in artifacts if not item["expired"]]
    run_by_id = {run["id"]: run for run in runs}
    eligible = [
        item for item in newest(live)
        if item["name"] in builds
        and not PROTECTED.search(item["name"])
        and run_by_id.get((item.get("workflow_run") or {}).get("id"), {}).get("conclusion") == "success"
    ]
    keep = {item["id"] for item in eligible[:KEEP_BUILDS]}
    # Preserve one installable version when newer unsigned packages occupy the first three slots.
    signed = next((item for item in eligible if item["name"] in policy["installable"]), None)
    if signed is not None:
        keep.add(signed["id"])

    purge_artifacts = []
    for item in newest(live):
        run = run_by_id.get((item.get("workflow_run") or {}).get("id"))
        if run is None or run["status"] != "completed":
            continue
        name = item["name"]
        if item["id"] in keep or PROTECTED.search(name):
            continue
        elapsed = age(item["created_at"], now)
        if (name in builds and run["conclusion"] == "success" and elapsed >= dt.timedelta(days=1)) or (
            (name in diagnostics or (name in builds and run["conclusion"] in FAILED_OUTCOMES))
            and elapsed >= dt.timedelta(days=3)
        ):
            purge_artifacts.append(item)

    # Unknown or protected live artifacts always prevent deleting their run.
    purge_ids = {item["id"] for item in purge_artifacts}
    runs_with_artifacts = {
        (item.get("workflow_run") or {}).get("id")
        for item in live if item["id"] not in purge_ids
    }
    keep_runs = {run["id"] for run in newest(runs)[:KEEP_RUNS]} | runs_with_artifacts
    if "build_workflows" in policy:
        completed = [run for run in newest(runs) if run["status"] == "completed"]
        keep_runs.update(run["id"] for run in completed[:KEEP_RUNS])
        if completed:
            latest_success = next((run for run in completed if run["conclusion"] == "success"), None)
            if latest_success is not None:
                keep_runs.add(latest_success["id"])
        for path in policy["build_workflows"]:
            build_runs = [run for run in completed if run.get("path", "").split("@", 1)[0] == path]
            keep_runs.update(run["id"] for run in build_runs[:KEEP_RUNS])
            success = next((
                run for run in build_runs
                if run["conclusion"] == "success"
                and (path not in policy.get("mode_workflows", ())
                     or run.get("display_title") == "Local Android APK")
            ), None)
            if success is not None:
                keep_runs.add(success["id"])
    keep_runs.update((item.get("workflow_run") or {}).get("id") for item in live if PROTECTED.search(item["name"]))
    purge_runs = [
        run for run in newest(runs)
        if run["status"] == "completed"
        and run["id"] not in keep_runs
        and not PROTECTED.search(run.get("name") or "")
        and age(run["updated_at"], now) >= dt.timedelta(days=7 if run["conclusion"] in FAILED_OUTCOMES else 14)
    ]
    return purge_artifacts, purge_runs


class GitHub:
    def __init__(self):
        self.root = f'{os.environ["GITHUB_API_URL"]}/repos/{os.environ["GITHUB_REPOSITORY"]}/actions'
        self.headers = {
            "Authorization": "Bearer " + os.environ["GH_TOKEN"],
            "Accept": "application/vnd.github+json",
            "X-GitHub-Api-Version": "2022-11-28",
        }

    def request(self, url, method="GET"):
        request = urllib.request.Request(url, headers=self.headers, method=method)
        return urllib.request.urlopen(request, timeout=30)

    def items(self, resource, key):
        url = f"{self.root}/{resource}?per_page=100"
        items = []
        while url:
            if not url.startswith(f"{self.root}/{resource}?"):
                raise ValueError("Unexpected GitHub pagination URL")
            with self.request(url) as response:
                items.extend(json.load(response)[key])
                link = re.search(r'<([^>]+)>; rel="next"', response.headers.get("Link", ""))
                url = link.group(1) if link else None
        return items

    def delete(self, resource, item_id):
        try:
            with self.request(f"{self.root}/{resource}/{int(item_id)}", "DELETE"):
                pass
        except urllib.error.HTTPError as error:
            if error.code != 404:
                raise


def main():
    api = GitHub()
    dry_run = os.environ.get("DRY_RUN", "").lower() == "true"
    policy = json.loads(Path(".github/actions-storage.json").read_text())
    if not os.environ["GITHUB_REPOSITORY"].lower().startswith("282hz/app-"):
        policy.pop("build_workflows", None)
    now = dt.datetime.now(dt.timezone.utc)
    artifacts = api.items("artifacts", "artifacts")
    runs = api.items("runs", "workflow_runs")
    old_artifacts, old_runs = plan(artifacts, runs, policy, now)

    for item in old_artifacts:
        print(f'{"Would remove" if dry_run else "Removing"} artifact {item["id"]}: {json.dumps(item["name"])}')
        if not dry_run:
            api.delete("artifacts", item["id"])

    if not dry_run and old_runs:
        # Recheck artifacts and run status before deleting runs, which removes all their associated data.
        current_artifacts = api.items("artifacts", "artifacts")
        current_runs = api.items("runs", "workflow_runs")
        _, safe_runs = plan(current_artifacts, current_runs, policy, now)
        # A newly created artifact, even if otherwise prunable, protects this run for this pass.
        occupied = {(item.get("workflow_run") or {}).get("id") for item in current_artifacts}
        safe_ids = {run["id"] for run in safe_runs} - occupied
        old_runs = [run for run in old_runs if run["id"] in safe_ids]

    for run in old_runs:
        print(f'{"Would remove" if dry_run else "Removing"} workflow run {run["id"]}')
        if not dry_run:
            api.delete("runs", run["id"])

    used = sum(item["size_in_bytes"] for item in artifacts if not item["expired"])
    reclaim = sum(item["size_in_bytes"] for item in old_artifacts)
    summary = (
        f'{"Dry run" if dry_run else "Applied"} · {used / 1048576:.1f} MiB before cleanup'
        f' · {reclaim / 1048576:.1f} MiB in disposable artifacts'
        f' · {len(old_artifacts)} artifacts · {len(old_runs)} workflow runs'
    )
    print(summary)
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as output:
        output.write(f"## Actions storage\n\n{summary}\n")
    if used - reclaim >= 250 * 1048576:
        print("::warning::Retained Actions artifacts use at least 250 MiB in this repository.")


if __name__ == "__main__":
    main()
