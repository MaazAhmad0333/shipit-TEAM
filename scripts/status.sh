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
if ! mkdir -p "$OUTPUT_DIR" 2>/dev/null || [ ! -w "$OUTPUT_DIR" ]; then
    OUTPUT_DIR="/tmp/live"
    mkdir -p "$OUTPUT_DIR"
fi
STATUS_FILE="$OUTPUT_DIR/status.html"

# 2. Collect System Metrics
HOSTNAME=$(hostname 2>/dev/null || echo "ubuntu-server")
TIMESTAMP=$(date -u '+%Y-%m-%d %H:%M:%S UTC')
UPTIME=$(uptime -p 2>/dev/null || uptime | sed 's/.*up \([^,]*\), .*/\1/')
LOAD=$(cat /proc/loadavg 2>/dev/null | awk '{print $1", "$2", "$3}' || uptime | awk -F'load average:' '{print $2}' | xargs)

# Memory
MEM_TOTAL=$(free -m 2>/dev/null | awk '/^Mem:/{print $2}' || echo 0)
MEM_USED=$(free -m 2>/dev/null | awk '/^Mem:/{print $3}' || echo 0)
MEM_PCT=0
if [ -n "$MEM_TOTAL" ] && [ "$MEM_TOTAL" -gt 0 ]; then
    MEM_PCT=$((MEM_USED * 100 / MEM_TOTAL))
    MEM_STR="${MEM_USED}MB / ${MEM_TOTAL}MB"
else
    MEM_STR="N/A"
fi

# Disk usage of root partition
DISK_USAGE=$(df -h / | awk 'NR==2 {print $5}' | tr -d '%' || echo 0)
DISK_USAGE=${DISK_USAGE:-0}
DISK_INFO=$(df -h / | awk 'NR==2 {print $3 " / " $2}')

# Nginx status
if systemctl is-active --quiet nginx 2>/dev/null || pgrep -x nginx >/dev/null 2>&1; then
    NGINX_STATUS="RUNNING"
    NGINX_BADGE_BG="#ECFDF5"
    NGINX_BADGE_TEXT="#059669"
    NGINX_BADGE_BORDER="#A7F3D0"
    DOT_COLOR="#059669"
    GLOBAL_STATUS="ALL SYSTEMS OPERATIONAL"
else
    NGINX_STATUS="STOPPED"
    NGINX_BADGE_BG="#FEF2F2"
    NGINX_BADGE_TEXT="#DC2626"
    NGINX_BADGE_BORDER="#FECACA"
    DOT_COLOR="#DC2626"
    GLOBAL_STATUS="DEGRADED SERVICE"
fi

# Live Release
REPO_DIR="/var/www/shipit-TEAM"
if [ -L "$TEAM_DIR/current" ]; then
    LIVE_RELEASE=$(basename "$(readlink -f "$TEAM_DIR/current")")
elif [ -d "$TEAM_DIR/current" ]; then
    LIVE_RELEASE="current (directory)"
elif [ -d "$REPO_DIR/.git" ]; then
    LIVE_RELEASE=$(git -c safe.directory='*' -C "$REPO_DIR" log -1 --format="%h (%an)" 2>/dev/null || echo "main")
else
    LIVE_RELEASE="None (initial setup)"
fi

# Deploys log (last 5 lines, seeded from git history if fewer than 3 lines)
DEPLOYS_LOG="$TEAM_DIR/deploys.log"
LINE_COUNT=0
if [ -f "$DEPLOYS_LOG" ]; then
    LINE_COUNT=$(wc -l < "$DEPLOYS_LOG" | tr -d ' ')
fi

if [ "$LINE_COUNT" -lt 3 ] && [ -d "$REPO_DIR/.git" ]; then
    SEED_CONTENT=$(TZ=UTC git -c safe.directory='*' -C "$REPO_DIR" log -n 5 --reverse --date=format-local:'%Y-%m-%d %H:%M:%S UTC' --format='%cd | %h | %an | %s' 2>/dev/null || true)
    if [ -n "$SEED_CONTENT" ]; then
        if [ -w "$DEPLOYS_LOG" ] || ( [ ! -e "$DEPLOYS_LOG" ] && [ -w "$TEAM_DIR" ] ); then
            printf '%s\n' "$SEED_CONTENT" > "$DEPLOYS_LOG" 2>/dev/null || true
        fi
    fi
fi

if [ -f "$DEPLOYS_LOG" ] && [ -s "$DEPLOYS_LOG" ]; then
    RAW_DEPLOYS=$(tail -n 5 "$DEPLOYS_LOG")
elif [ -n "${SEED_CONTENT:-}" ]; then
    RAW_DEPLOYS="$SEED_CONTENT"
else
    RAW_DEPLOYS="No deployments logged yet."
fi

# Escape HTML special chars for safe rendering
LAST_DEPLOYS=$(printf '%s\n' "$RAW_DEPLOYS" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g')

# Progress bar colors
MEM_BAR_COLOR="#2563EB"
if [ "$MEM_PCT" -gt 85 ]; then
    MEM_BAR_COLOR="#DC2626"
fi

DISK_BAR_COLOR="#059669"
if [ "$DISK_USAGE" -gt 80 ]; then
    DISK_BAR_COLOR="#DC2626"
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
    GLOBAL_STATUS="INCIDENT WARNING"
    DOT_COLOR="#DC2626"
fi

PREV_STATE=$(cat "$STATE_FILE" 2>/dev/null || echo "OK")
if [ "$CURRENT_STATE" != "$PREV_STATE" ]; then
    echo "$CURRENT_STATE" > "$STATE_FILE"
    WEBHOOK_FILE="/home/deploy/.slack_webhook"
    if [ ! -f "$WEBHOOK_FILE" ] && [ -f "$REPO_DIR/.slack_webhook" ]; then
        WEBHOOK_FILE="$REPO_DIR/.slack_webhook"
    fi
    if [ ! -f "$WEBHOOK_FILE" ] && [ -f "$TEAM_DIR/.slack_webhook" ]; then
        WEBHOOK_FILE="$TEAM_DIR/.slack_webhook"
    fi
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
    <title>Server Telemetry — ShipIt Team Alpha</title>
    <link rel="preconnect" href="https://fonts.googleapis.com">
    <link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
    <link href="https://fonts.googleapis.com/css2?family=JetBrains+Mono:wght@400;500;600;700&family=Plus+Jakarta+Sans:wght@400;500;600;700&family=Space+Grotesk:wght@500;600;700&display=swap" rel="stylesheet">
    <style>
        :root {
            --bg: #FAF9F5;
            --surface: #FFFFFF;
            --well: #F3F1EC;
            --text-primary: #111110;
            --text-secondary: #575653;
            --text-muted: #8C8A84;
            --border: #E6E4DD;
            --border-strong: #D5D2C8;
            --emerald: #059669;
            --emerald-soft: #ECFDF5;
            --cobalt: #2563EB;
            --cobalt-soft: #EFF6FF;
            --red: #DC2626;
            --red-soft: #FEF2F2;
            --red-border: #FECACA;
            --shadow-sm: 0 1px 2px rgba(17, 17, 16, 0.04);
            --shadow-md: 0 12px 32px -12px rgba(17, 17, 16, 0.08), 0 2px 6px -1px rgba(17, 17, 16, 0.04);
        }

        * { box-sizing: border-box; margin: 0; padding: 0; }

        body {
            font-family: 'Plus Jakarta Sans', -apple-system, BlinkMacSystemFont, sans-serif;
            background-color: var(--bg);
            background-image: radial-gradient(#DCD9CE 1px, transparent 1px);
            background-size: 24px 24px;
            color: var(--text-primary);
            line-height: 1.5;
            -webkit-font-smoothing: antialiased;
            min-height: 100vh;
            display: flex;
            flex-direction: column;
        }

        .mono {
            font-family: 'JetBrains Mono', ui-monospace, SFMono-Regular, monospace;
            font-variant-numeric: tabular-nums;
        }

        /* Top Architectural Status Bar */
        .topbar {
            background: rgba(255, 255, 255, 0.88);
            backdrop-filter: blur(12px);
            -webkit-backdrop-filter: blur(12px);
            border-bottom: 1px solid var(--border);
            position: sticky;
            top: 0;
            z-index: 20;
        }

        .topbar-inner {
            max-width: 1180px;
            margin: 0 auto;
            padding: 0.9rem 1.5rem;
            display: flex;
            flex-wrap: wrap;
            justify-content: space-between;
            align-items: center;
            gap: 1rem;
        }

        .brand-lockup {
            display: flex;
            align-items: center;
            gap: 0.75rem;
            font-family: 'Space Grotesk', sans-serif;
            font-weight: 700;
            font-size: 0.95rem;
            letter-spacing: 0.04em;
            text-transform: uppercase;
            color: var(--text-primary);
        }

        .pulse-dot {
            width: 9px;
            height: 9px;
            border-radius: 9999px;
            background: ${DOT_COLOR};
            box-shadow: 0 0 0 0 ${DOT_COLOR}66;
            animation: pulse 2.2s infinite;
        }

        @keyframes pulse {
            0% { box-shadow: 0 0 0 0 ${DOT_COLOR}66; }
            70% { box-shadow: 0 0 0 8px ${DOT_COLOR}00; }
            100% { box-shadow: 0 0 0 0 ${DOT_COLOR}00; }
        }

        .topbar-meta {
            display: flex;
            flex-wrap: wrap;
            align-items: center;
            gap: 0.65rem;
        }

        .pill {
            display: inline-flex;
            align-items: center;
            gap: 0.45rem;
            padding: 0.35rem 0.8rem;
            border-radius: 9999px;
            border: 1px solid var(--border);
            background: var(--surface);
            font-size: 0.75rem;
            font-weight: 600;
            color: var(--text-secondary);
        }

        .pill-live {
            background: var(--well);
            color: var(--text-primary);
            border-color: var(--border-strong);
        }

        /* Main Container */
        .container {
            max-width: 1180px;
            width: 100%;
            margin: 0 auto;
            padding: 3.25rem 1.5rem 4rem;
            flex: 1;
        }

        /* Editorial Hero */
        .hero {
            display: flex;
            flex-wrap: wrap;
            justify-content: space-between;
            align-items: flex-end;
            gap: 2rem;
            padding-bottom: 2.5rem;
            border-bottom: 1px solid var(--border);
            margin-bottom: 2.5rem;
        }

        .kicker {
            font-family: 'JetBrains Mono', monospace;
            font-size: 0.78rem;
            font-weight: 600;
            letter-spacing: 0.1em;
            text-transform: uppercase;
            color: var(--cobalt);
            margin-bottom: 0.85rem;
        }

        .hero h1 {
            font-family: 'Space Grotesk', sans-serif;
            font-size: clamp(2.25rem, 5vw, 3.65rem);
            font-weight: 700;
            letter-spacing: -0.035em;
            line-height: 1.03;
            color: var(--text-primary);
            margin-bottom: 0.85rem;
        }

        .hero-sub {
            color: var(--text-secondary);
            font-size: 1rem;
            max-width: 580px;
        }

        .hero-actions {
            display: flex;
            flex-wrap: wrap;
            gap: 0.75rem;
        }

        .btn-pill {
            display: inline-flex;
            align-items: center;
            gap: 0.5rem;
            padding: 0.7rem 1.25rem;
            border-radius: 9999px;
            font-size: 0.875rem;
            font-weight: 600;
            text-decoration: none;
            transition: transform 0.18s ease, box-shadow 0.18s ease, background-color 0.18s ease;
        }

        .btn-pill:hover {
            transform: translateY(-2px);
            box-shadow: var(--shadow-md);
        }

        .btn-primary {
            background: var(--text-primary);
            color: #FFFFFF;
        }

        .btn-primary:hover {
            background: #272725;
        }

        .btn-secondary {
            background: var(--surface);
            color: var(--text-primary);
            border: 1px solid var(--border-strong);
        }

        .btn-secondary:hover {
            background: var(--well);
        }

        /* Red Warning Banner */
        .alert-banner {
            background: var(--red-soft);
            border: 1.5px solid var(--red);
            border-left-width: 6px;
            border-radius: 14px;
            padding: 1.25rem 1.5rem;
            margin-bottom: 2.25rem;
            color: #991B1B;
            box-shadow: var(--shadow-sm);
        }

        .alert-title {
            font-family: 'Space Grotesk', sans-serif;
            font-size: 0.85rem;
            font-weight: 700;
            letter-spacing: 0.08em;
            text-transform: uppercase;
            color: var(--red);
            margin-bottom: 0.4rem;
        }

        .alert-banner p {
            font-weight: 600;
            font-size: 0.98rem;
        }

        /* Bento Telemetry Grid */
        .bento-grid {
            display: grid;
            grid-template-columns: repeat(3, minmax(0, 1fr));
            gap: 1.25rem;
            margin-bottom: 3rem;
        }

        @media (max-width: 920px) {
            .bento-grid { grid-template-columns: repeat(2, minmax(0, 1fr)); }
        }
        @media (max-width: 600px) {
            .bento-grid { grid-template-columns: 1fr; }
        }

        .card {
            background: var(--surface);
            border: 1px solid var(--border);
            border-radius: 18px;
            padding: 1.5rem 1.6rem;
            box-shadow: var(--shadow-sm);
            display: flex;
            flex-direction: column;
            justify-content: space-between;
            min-height: 168px;
            transition: transform 0.2s ease, box-shadow 0.2s ease, border-color 0.2s ease;
        }

        .card:hover {
            transform: translateY(-2px);
            box-shadow: var(--shadow-md);
            border-color: var(--border-strong);
        }

        .card-head {
            display: flex;
            justify-content: space-between;
            align-items: center;
            margin-bottom: 1.25rem;
        }

        .card-label {
            font-size: 0.78rem;
            font-weight: 600;
            text-transform: uppercase;
            letter-spacing: 0.07em;
            color: var(--text-muted);
        }

        .card-index {
            font-family: 'JetBrains Mono', monospace;
            font-size: 0.75rem;
            font-weight: 600;
            color: var(--text-muted);
            background: var(--well);
            padding: 0.2rem 0.5rem;
            border-radius: 6px;
        }

        .card-value {
            font-family: 'Space Grotesk', sans-serif;
            font-size: 1.65rem;
            font-weight: 700;
            letter-spacing: -0.025em;
            color: var(--text-primary);
            line-height: 1.2;
            word-break: break-word;
        }

        .card-value.mono-val {
            font-family: 'JetBrains Mono', monospace;
            font-size: 1.38rem;
        }

        .card-foot {
            margin-top: 1rem;
            font-size: 0.8rem;
            color: var(--text-secondary);
        }

        .status-badge {
            display: inline-flex;
            align-items: center;
            gap: 0.5rem;
            padding: 0.45rem 0.95rem;
            border-radius: 9999px;
            background: ${NGINX_BADGE_BG};
            color: ${NGINX_BADGE_TEXT};
            border: 1px solid ${NGINX_BADGE_BORDER};
            font-family: 'JetBrains Mono', monospace;
            font-size: 0.95rem;
            font-weight: 700;
            letter-spacing: 0.04em;
        }

        .progress-wrap {
            margin-top: 0.9rem;
        }

        .progress-meta {
            display: flex;
            justify-content: space-between;
            font-family: 'JetBrains Mono', monospace;
            font-size: 0.76rem;
            color: var(--text-secondary);
            margin-bottom: 0.4rem;
        }

        .progress-track {
            width: 100%;
            height: 7px;
            background: var(--well);
            border-radius: 9999px;
            overflow: hidden;
            border: 1px solid var(--border);
        }

        .progress-fill {
            height: 100%;
            border-radius: 9999px;
            transition: width 0.4s ease;
        }

        /* Editorial Ledger Section */
        .section-header {
            display: flex;
            flex-wrap: wrap;
            justify-content: space-between;
            align-items: flex-end;
            gap: 1rem;
            margin-bottom: 1.25rem;
        }

        .section-title {
            font-family: 'Space Grotesk', sans-serif;
            font-size: 1.5rem;
            font-weight: 700;
            letter-spacing: -0.02em;
            color: var(--text-primary);
        }

        .ledger-card {
            background: var(--surface);
            border: 1px solid var(--border);
            border-radius: 18px;
            overflow: hidden;
            box-shadow: var(--shadow-sm);
        }

        .ledger-toolbar {
            background: var(--well);
            border-bottom: 1px solid var(--border);
            padding: 0.85rem 1.4rem;
            display: flex;
            justify-content: space-between;
            align-items: center;
            font-family: 'JetBrains Mono', monospace;
            font-size: 0.78rem;
            color: var(--text-secondary);
        }

        .ledger-body {
            padding: 1.25rem 1.4rem;
            background: var(--surface);
        }

        .ledger-pre {
            font-family: 'JetBrains Mono', monospace;
            font-size: 0.84rem;
            line-height: 1.8;
            color: var(--text-primary);
            white-space: pre-wrap;
            word-break: break-word;
            overflow-x: auto;
        }

        /* Architectural Footer */
        .site-footer {
            border-top: 1px solid var(--border);
            background: rgba(255, 255, 255, 0.7);
            margin-top: auto;
        }

        .footer-inner {
            max-width: 1180px;
            margin: 0 auto;
            padding: 1.75rem 1.5rem;
            display: flex;
            flex-wrap: wrap;
            justify-content: space-between;
            align-items: center;
            gap: 1rem;
            font-size: 0.82rem;
            color: var(--text-secondary);
        }

        .footer-team {
            font-family: 'JetBrains Mono', monospace;
            font-size: 0.76rem;
            color: var(--text-muted);
        }
    </style>
</head>
<body>
    <nav class="topbar">
        <div class="topbar-inner">
            <div class="brand-lockup">
                <span class="pulse-dot"></span>
                <span>SHIPIT // TEAM ALPHA</span>
            </div>
            <div class="topbar-meta">
                <span class="pill mono">${GLOBAL_STATUS}</span>
                <span class="pill mono">HOST: ${HOSTNAME}</span>
                <span class="pill pill-live mono">30s AUTO-REFRESH</span>
            </div>
        </div>
    </nav>

    <main class="container">
        <section class="hero">
            <div>
                <div class="kicker mono">01 / INFRASTRUCTURE TELEMETRY</div>
                <h1>Live System Status</h1>
                <p class="hero-sub">
                    Real-time operational health, resource utilization, and release ledger for
                    <span class="mono" style="color: var(--text-primary); font-weight: 600;">shipit.muhammadjunaid.dev</span>.
                    Snapshot written <span class="mono" style="color: var(--text-primary);">${TIMESTAMP}</span>.
                </p>
            </div>
            <div class="hero-actions">
                <a href="/" class="btn-pill btn-secondary">&larr; Back to Team Homepage</a>
                <a href="/live/report.html" class="btn-pill btn-primary">Traffic Analytics &rarr;</a>
            </div>
        </section>

EOF

# Inject Red Warning Banner if Disk > 80% or Nginx Stopped
if [ ${#WARNINGS[@]} -gt 0 ]; then
    cat <<EOF >> "$STATUS_FILE"
        <section class="alert-banner">
            <div class="alert-title">CRITICAL INFRASTRUCTURE WARNING</div>
EOF
    for w in "${WARNINGS[@]}"; do
        echo "            <p>⚠️ ${w}</p>" >> "$STATUS_FILE"
    done
    cat <<EOF >> "$STATUS_FILE"
        </section>
EOF
fi

cat <<EOF >> "$STATUS_FILE"
        <section class="bento-grid">
            <!-- 01: Nginx Status -->
            <article class="card">
                <div class="card-head">
                    <span class="card-label">Nginx Web Server</span>
                    <span class="card-index">01</span>
                </div>
                <div>
                    <span class="status-badge">● ${NGINX_STATUS}</span>
                </div>
                <div class="card-foot">Reverse proxy &amp; TLS termination active</div>
            </article>

            <!-- 02: Uptime -->
            <article class="card">
                <div class="card-head">
                    <span class="card-label">System Uptime</span>
                    <span class="card-index">02</span>
                </div>
                <div class="card-value">${UPTIME}</div>
                <div class="card-foot">Continuous availability on cloud VM</div>
            </article>

            <!-- 03: System Load -->
            <article class="card">
                <div class="card-head">
                    <span class="card-label">Load Average</span>
                    <span class="card-index">03</span>
                </div>
                <div class="card-value mono-val">${LOAD}</div>
                <div class="card-foot">1 min &bull; 5 min &bull; 15 min intervals</div>
            </article>

            <!-- 04: Memory Usage -->
            <article class="card">
                <div class="card-head">
                    <span class="card-label">Memory Allocation</span>
                    <span class="card-index">04</span>
                </div>
                <div class="card-value mono-val">${MEM_STR}</div>
                <div class="progress-wrap">
                    <div class="progress-meta">
                        <span>RAM Utilization</span>
                        <span>${MEM_PCT}%</span>
                    </div>
                    <div class="progress-track">
                        <div class="progress-fill" style="width: ${MEM_PCT}%; background: ${MEM_BAR_COLOR};"></div>
                    </div>
                </div>
            </article>

            <!-- 05: Disk Usage -->
            <article class="card">
                <div class="card-head">
                    <span class="card-label">Root Volume (/)</span>
                    <span class="card-index">05</span>
                </div>
                <div class="card-value mono-val">${DISK_INFO}</div>
                <div class="progress-wrap">
                    <div class="progress-meta">
                        <span>Storage Used (Alert &gt; 80%)</span>
                        <span>${DISK_USAGE}%</span>
                    </div>
                    <div class="progress-track">
                        <div class="progress-fill" style="width: ${DISK_USAGE}%; background: ${DISK_BAR_COLOR};"></div>
                    </div>
                </div>
            </article>

            <!-- 06: Active Release -->
            <article class="card">
                <div class="card-head">
                    <span class="card-label">Current Live Release</span>
                    <span class="card-index">06</span>
                </div>
                <div class="card-value mono-val" style="color: var(--cobalt); font-size: 1.2rem;">${LIVE_RELEASE}</div>
                <div class="card-foot">Served from production release root</div>
            </article>
        </section>

        <section>
            <div class="section-header">
                <div>
                    <div class="kicker mono" style="margin-bottom: 0.35rem;">02 / DEPLOYMENT LEDGER</div>
                    <h2 class="section-title">Recent Deployments</h2>
                </div>
                <span class="pill mono">SOURCE: deploys.log &bull; LAST 5 ENTRIES</span>
            </div>

            <div class="ledger-card">
                <div class="ledger-toolbar">
                    <span>TIMESTAMP (UTC) | COMMIT | AUTHOR | SUMMARY</span>
                    <span>STATUS: SYNCED</span>
                </div>
                <div class="ledger-body">
                    <pre class="ledger-pre">${LAST_DEPLOYS}</pre>
                </div>
            </div>
        </section>
    </main>

    <footer class="site-footer">
        <div class="footer-inner">
            <span><strong>ShipIt Team Alpha</strong> &mdash; Automated Server Observability (Task A11)</span>
            <span class="footer-team">Muhammad Junaid &bull; Maaz Ahmad &bull; Emaan Humayun &bull; Adnan Afridi</span>
        </div>
    </footer>
</body>
</html>
EOF

# Sync generated status.html to active Nginx serving paths if writable
for TARGET_PATH in \
    "/var/www/shipit-TEAM/site/status.html" \
    "/var/www/shipit-TEAM/live/status.html" \
    "/var/www/TEAM/live/status.html"; do
    TARGET_DIR=$(dirname "$TARGET_PATH")
    if [ -d "$TARGET_DIR" ] && [ "$STATUS_FILE" != "$TARGET_PATH" ]; then
        if [ -w "$TARGET_PATH" ] || ( [ ! -e "$TARGET_PATH" ] && [ -w "$TARGET_DIR" ] ); then
            cat "$STATUS_FILE" > "$TARGET_PATH" 2>/dev/null || true
        fi
    fi
done

echo "Status page written to: $STATUS_FILE"
