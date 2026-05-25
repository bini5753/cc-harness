#!/usr/bin/env python3
"""
migrate.py - Registry schema migration tool for cc-harness.

Handles non-destructive schema migrations with automatic backups.
"""

import argparse
import json
import os
import shutil
import sys
from datetime import datetime, timezone

CURRENT_SCHEMA_VERSION = "1.0.0"

REGISTRY_DIRS = [
    "guardrails",
    "projects",
    "profiles",
    "security",
    "auto-mode",
    "schedules",
    "cloud-tasks",
    "plan-capabilities",
]

REGISTRY_FILES = [
    "schema-version.json",
    "current-stack.json",
]


def load_schema_version(registry_dir):
    """Load schema-version.json from registry_dir. Returns default if missing."""
    path = os.path.join(registry_dir, "schema-version.json")
    if not os.path.exists(path):
        return {"schema_version": "0.0.0"}
    with open(path, "r") as f:
        return json.load(f)


def version_tuple(version_str):
    """Convert version string like '1.0.0' to tuple (1, 0, 0) for comparison."""
    try:
        parts = version_str.strip().split(".")
        return tuple(int(p) for p in parts)
    except (ValueError, AttributeError):
        return (0, 0, 0)


def create_backup(registry_dir):
    """Create a snapshot backup of the registry. Returns snapshot directory name."""
    timestamp = datetime.now().strftime("%Y%m%d-%H%M%S")
    snapshot_name = f"{timestamp}-pre-migration"
    snapshots_dir = os.path.join(registry_dir, "snapshots")
    os.makedirs(snapshots_dir, exist_ok=True)
    snapshot_path = os.path.join(snapshots_dir, snapshot_name)
    os.makedirs(snapshot_path, exist_ok=True)

    # Copy directories
    for dir_name in REGISTRY_DIRS:
        src = os.path.join(registry_dir, dir_name)
        if os.path.exists(src):
            dst = os.path.join(snapshot_path, dir_name)
            shutil.copytree(src, dst)

    # Copy individual files
    for file_name in REGISTRY_FILES:
        src = os.path.join(registry_dir, file_name)
        if os.path.exists(src):
            dst = os.path.join(snapshot_path, file_name)
            shutil.copy2(src, dst)

    return snapshot_name


def cmd_check(args):
    """Compare schema versions and report migration status."""
    registry_dir = args.registry_dir
    schema_data = load_schema_version(registry_dir)
    current_version = schema_data.get("schema_version", "0.0.0")
    target_version = CURRENT_SCHEMA_VERSION

    if version_tuple(current_version) >= version_tuple(target_version):
        result = {
            "status": "up_to_date",
            "current_version": current_version,
            "target_version": target_version,
        }
    else:
        result = {
            "status": "migration_needed",
            "current_version": current_version,
            "target_version": target_version,
        }

    print(json.dumps(result))


def cmd_run(args):
    """Execute migration if needed."""
    registry_dir = args.registry_dir
    schema_data = load_schema_version(registry_dir)
    current_version = schema_data.get("schema_version", "0.0.0")
    target_version = CURRENT_SCHEMA_VERSION

    if version_tuple(current_version) >= version_tuple(target_version):
        result = {
            "status": "already_up_to_date",
            "current_version": current_version,
            "target_version": target_version,
        }
        print(json.dumps(result))
        return

    # Create backup snapshot
    snapshot_name = create_backup(registry_dir)

    # Apply migrations
    migrations_applied = []

    # Migration for versions < 1.0.0: ensure directory structure exists
    if version_tuple(current_version) < (1, 0, 0):
        for dir_name in REGISTRY_DIRS:
            dir_path = os.path.join(registry_dir, dir_name)
            os.makedirs(dir_path, exist_ok=True)
        migrations_applied.append("ensure_directory_structure_v1_0_0")

    # Update schema-version.json
    now_iso = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    new_schema_data = dict(schema_data)
    new_schema_data["schema_version"] = target_version
    new_schema_data["last_migrated_at"] = now_iso

    schema_path = os.path.join(registry_dir, "schema-version.json")
    with open(schema_path, "w") as f:
        json.dump(new_schema_data, f, indent=2)
        f.write("\n")

    result = {
        "status": "migrated",
        "from_version": current_version,
        "to_version": target_version,
        "snapshot": snapshot_name,
        "migrations_applied": migrations_applied,
    }
    print(json.dumps(result))


def main():
    parser = argparse.ArgumentParser(
        description="cc-harness registry schema migration tool"
    )
    subparsers = parser.add_subparsers(dest="command", required=True)

    # check subcommand
    check_parser = subparsers.add_parser(
        "check", help="Check if migration is needed"
    )
    check_parser.add_argument(
        "--registry-dir",
        required=True,
        help="Path to registry directory",
    )

    # run subcommand
    run_parser = subparsers.add_parser(
        "run", help="Run migration"
    )
    run_parser.add_argument(
        "--registry-dir",
        required=True,
        help="Path to registry directory",
    )

    args = parser.parse_args()

    if args.command == "check":
        cmd_check(args)
    elif args.command == "run":
        cmd_run(args)
    else:
        parser.print_help()
        sys.exit(1)


if __name__ == "__main__":
    main()
