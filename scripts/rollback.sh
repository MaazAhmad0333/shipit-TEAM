#!/usr/bin/env bash
# scripts/rollback.sh - Roll back to the previous deployed version (Task A10)
set -euo pipefail

REPO_DIR="/var/www/shipit-TEAM"
TEAM_DIR="/var/www/TEAM"

if [ -d "$REPO_DIR/.git" ]; then
    cd "$REPO_DIR"
else
    echo "ERROR: Repository directory not found at $REPO_DIR" >&2
    exit 1
fi

CURRENT_COMMIT=$(git rev-parse --short HEAD)
PREV_COMMIT=$(git rev-parse --short HEAD~1 2>/dev/null || true)

if [ -z "$PREV_COMMIT" ]; then
    echo "ERROR: No older release found in git history to roll back to." >&2
    exit 1
fi

echo "Initiating rollback from ${CURRENT_COMMIT} to previous release ${PREV_COMMIT}..."

# Reset working tree to the previous release
git reset --hard HEAD~1

NOW=$(TZ=UTC date '+%Y-%m-%d %H:%M:%S UTC')
AUTHOR=$(git log -1 --format='%an')
SUBJECT=$(git log -1 --format='%s')
LOG_LINE="${NOW} | ${PREV_COMMIT} | Rollback (${AUTHOR}) | Reverted to ${PREV_COMMIT}: ${SUBJECT}"

# 1. Append to shipit-TEAM/deploys.log
if [ -w "$REPO_DIR/deploys.log" ] || [ -w "$REPO_DIR" ]; then
    echo "$LOG_LINE" >> "$REPO_DIR/deploys.log"
fi

# 2. Append to /var/www/TEAM/deploys.log if present
if [ -d "$TEAM_DIR" ] && ( [ -w "$TEAM_DIR/deploys.log" ] || [ -w "$TEAM_DIR" ] ); then
    echo "$LOG_LINE" >> "$TEAM_DIR/deploys.log" 2>/dev/null || true
fi

# 3. Regenerate status and traffic report
if [ -f "$REPO_DIR/scripts/status.sh" ]; then
    bash "$REPO_DIR/scripts/status.sh" || true
fi

if [ -f "$REPO_DIR/scripts/traffic-report.sh" ]; then
    bash "$REPO_DIR/scripts/traffic-report.sh" || true
fi

echo "SUCCESS: Rollback complete. Live release is now ${PREV_COMMIT}."
