#!/usr/bin/env bash
set -euo pipefail

# 1. Determine TEAM directory
TEAM="${TEAM:-alpha}"
if [ -d "/var/www/alpha" ]; then
    TEAM_DIR="/var/www/alpha"
elif [ -d "/var/www/ALP" ]; then
    TEAM_DIR="/var/www/ALP"
elif [ -d "/var/www/shipit-TEAM" ]; then
    TEAM_DIR="/var/www/shipit-TEAM"
else
    TEAM_DIR="/var/www/$TEAM"
fi

OUTPUT_DIR="$TEAM_DIR/live"
if ! mkdir -p "$OUTPUT_DIR" 2>/dev/null; then
    OUTPUT_DIR="/tmp/live"
    mkdir -p "$OUTPUT_DIR"
fi
STATUS_FILE="$OUTPUT_DIR/status.html"

# 2. Collect System Metrics
HOSTNAME=$(hostname 2>/dev/null || echo "ubuntu-server")
TIMESTAMP=$(date -u '+%Y-%m-%d %H:%M:%S UTC')
UPTIME=$(uptime -p 2>/dev/null || uptime | sed 's/.*up \([^,]*\), .*/\1/')
LOAD=$(cat /proc/loadavg 2>/dev/null | awk '{print $1", "$2", "$3}' || uptime | awk -F'load average:' '{print $2}')

# Memory
MEM_TOTAL=$(free -m 2>/dev/null | awk '/^Mem:/{print $2}')
MEM_USED=$(free -m 2>/dev/null | awk '/^Mem:/{print $3}')
if [ -n "$MEM_TOTAL" ] && [ "$MEM_TOTAL" -gt 0 ]; then
    MEM_PCT=$((MEM_USED * 100 / MEM_TOTAL))
    MEM_STR="${MEM_USED}MB / ${MEM_TOTAL}MB (${MEM_PCT}%)"
else
    MEM_STR="N/A"
fi

# Disk usage of root partition
DISK_USAGE=$(df -h / | awk 'NR==2 {print $5}' | tr -d '%')
DISK_INFO=$(df -h / | awk 'NR==2 {print $3 " / " $2 " (" $5 ")"}')

# Nginx status
if systemctl is-active --quiet nginx 2>/dev/null || pgrep -x nginx >/dev/null 2>&1; then
    NGINX_STATUS="RUNNING"
    NGINX_COLOR="#22c55e"
else
    NGINX_STATUS="STOPPED"
    NGINX_COLOR="#ef4444"
fi

# Live Release
if [ -L "$TEAM_DIR/current" ]; then
    LIVE_RELEASE=$(basename "$(readlink -f "$TEAM_DIR/current")")
elif [ -d "$TEAM_DIR/current" ]; then
    LIVE_RELEASE="current (directory)"
else
    LIVE_RELEASE="None (initial setup)"
fi

# Deploys log (last 5 lines)
DEPLOYS_LOG="$TEAM_DIR/deploys.log"
if [ -f "$DEPLOYS_LOG" ]; then
    LAST_DEPLOYS=$(tail -n 5 "$DEPLOYS_LOG")
else
    LAST_DEPLOYS="No deployments logged yet."
fi

# 3. Check for Warnings
WARNINGS=()
if [ "$DISK_USAGE" -gt 80 ]; then
    WARNINGS+=("WARNING: Disk space is critically low (${DISK_USAGE}% used, limit 80%)!")
fi
if [ "$NGINX_STATUS" != "RUNNING" ]; then
    WARNINGS+=("WARNING: Nginx web server is NOT running!")
fi

# Stretch: Alert to Slack if warning state changes
STATE_FILE="/tmp/.server_warning_state"
CURRENT_STATE="OK"
if [ ${#WARNINGS[@]} -gt 0 ]; then
    CURRENT_STATE="WARN"
fi

PREV_STATE=$(cat "$STATE_FILE" 2>/dev/null || echo "OK")
if [ "$CURRENT_STATE" != "$PREV_STATE" ]; then
    echo "$CURRENT_STATE" > "$STATE_FILE"
    WEBHOOK_FILE="/home/deploy/.slack_webhook"
    if [ -f "$WEBHOOK_FILE" ]; then
        WEBHOOK_URL=$(cat "$WEBHOOK_FILE")
        if [ -n "$WEBHOOK_URL" ]; then
            if [ "$CURRENT_STATE" == "WARN" ]; then
                MSG="🚨 *SERVER ALERT on ${HOSTNAME}*: ${WARNINGS[*]}"
                COLOR="#ef4444"
            else
                MSG="✅ *SERVER RECOVERED on ${HOSTNAME}*: All checks normal (Nginx running, Disk < 80%)."
                COLOR="#22c55e"
            fi
            curl -s -X POST -H 'Content-type: application/json' \
                --data "{\"attachments\":[{\"color\":\"$COLOR\",\"text\":\"$MSG\"}]}" \
                "$WEBHOOK_URL" >/dev/null 2>&1 || true
        fi
    fi
fi

# 4. Generate status.html
cat <<EOF > "$STATUS_FILE"
<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <meta http-equiv="refresh" content="30">
    <title>Server Status - ShipIt Team Alpha</title>
    <style>
        :root {
            --bg: #0f172a;
            --card-bg: #1e293b;
            --border: #334155;
            --text: #f8fafc;
            --muted: #94a3b8;
            --accent: #38bdf8;
            --green: #22c55e;
            --red: #ef4444;
        }
        * { box-sizing: border-box; margin: 0; padding: 0; }
        body {
            font-family: system-ui, -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif;
            background: var(--bg);
            color: var(--text);
            padding: 2rem 1rem;
            line-height: 1.5;
        }
        .container { max-width: 900px; margin: 0 auto; }
        header { text-align: center; margin-bottom: 2rem; }
        h1 { font-size: 2rem; margin-bottom: 0.5rem; color: #ffffff; }
        .timestamp { color: var(--muted); font-size: 0.95rem; }
        .alert-box {
            background: rgba(239, 68, 68, 0.15);
            border: 2px solid var(--red);
            border-radius: 0.5rem;
            padding: 1rem 1.5rem;
            margin-bottom: 2rem;
            color: #fca5a5;
            font-weight: 600;
        }
        .grid {
            display: grid;
            grid-template-columns: repeat(auto-fit, minmax(240px, 1fr));
            gap: 1rem;
            margin-bottom: 2rem;
        }
        .card {
            background: var(--card-bg);
            border: 1px solid var(--border);
            border-radius: 0.75rem;
            padding: 1.25rem;
        }
        .card-label {
            font-size: 0.8rem;
            text-transform: uppercase;
            letter-spacing: 0.05em;
            color: var(--muted);
            margin-bottom: 0.35rem;
        }
        .card-value {
            font-size: 1.25rem;
            font-weight: 700;
            color: #ffffff;
        }
        .status-badge {
            display: inline-block;
            padding: 0.2rem 0.6rem;
            border-radius: 9999px;
            font-size: 0.85rem;
            font-weight: 700;
            color: #ffffff;
            background: ${NGINX_COLOR};
        }
        .section-card {
            background: var(--card-bg);
            border: 1px solid var(--border);
            border-radius: 0.75rem;
            padding: 1.5rem;
            margin-bottom: 2rem;
        }
        .section-title {
            font-size: 1.1rem;
            margin-bottom: 1rem;
            color: var(--accent);
            display: flex;
            justify-content: space-between;
            align-items: center;
        }
        pre {
            background: #090d16;
            border: 1px solid #1e293b;
            border-radius: 0.5rem;
            padding: 1rem;
            overflow-x: auto;
            font-family: monospace;
            font-size: 0.85rem;
            color: #cbd5e1;
            white-space: pre-wrap;
            word-break: break-all;
        }
        .nav-links {
            text-align: center;
            margin-top: 2rem;
        }
        .nav-links a {
            color: var(--accent);
            text-decoration: none;
            margin: 0 0.75rem;
            font-weight: 500;
        }
        .nav-links a:hover { text-decoration: underline; }
    </style>
</head>
<body>
    <div class="container">
        <header>
            <h1>Server Live Status</h1>
            <p class="timestamp">Host: <strong>${HOSTNAME}</strong> &bull; Generated at: <strong>${TIMESTAMP}</strong> (Auto-refreshes every 30s)</p>
        </header>

EOF

# Inject Warnings if any
if [ ${#WARNINGS[@]} -gt 0 ]; then
    cat <<EOF >> "$STATUS_FILE"
        <div class="alert-box">
EOF
    for w in "${WARNINGS[@]}"; do
        echo "            <p>⚠️ ${w}</p>" >> "$STATUS_FILE"
    done
    cat <<EOF >> "$STATUS_FILE"
        </div>
EOF
fi

cat <<EOF >> "$STATUS_FILE"
        <div class="grid">
            <div class="card">
                <div class="card-label">Nginx Web Server</div>
                <div class="card-value"><span class="status-badge">${NGINX_STATUS}</span></div>
            </div>
            <div class="card">
                <div class="card-label">Uptime</div>
                <div class="card-value">${UPTIME}</div>
            </div>
            <div class="card">
                <div class="card-label">System Load (1, 5, 15m)</div>
                <div class="card-value">${LOAD}</div>
            </div>
            <div class="card">
                <div class="card-label">Memory Usage</div>
                <div class="card-value">${MEM_STR}</div>
            </div>
            <div class="card">
                <div class="card-label">Disk Usage (Root /)</div>
                <div class="card-value">${DISK_INFO}</div>
            </div>
            <div class="card">
                <div class="card-label">Current Live Release</div>
                <div class="card-value" style="font-family: monospace; font-size: 1rem; color: var(--accent);">${LIVE_RELEASE}</div>
            </div>
        </div>

        <div class="section-card">
            <div class="section-title">
                <span>Recent Deployments (deploys.log)</span>
                <span style="font-size: 0.85rem; color: var(--muted);">Last 5 Entries</span>
            </div>
            <pre>${LAST_DEPLOYS}</pre>
        </div>

        <div class="nav-links">
            <a href="/">&larr; Back to Team Homepage</a>
            <a href="/live/report.html">Traffic Report &rarr;</a>
        </div>
    </div>
</body>
</html>
EOF

echo "Status page written to: $STATUS_FILE"
