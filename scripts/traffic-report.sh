#!/usr/bin/env bash
set -euo pipefail

# 1. Determine TEAM directory and output paths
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
REPORT_FILE="$OUTPUT_DIR/report.html"

# 2. Locate Nginx access log
LOG_FILE="/var/log/nginx/TEAM.access.log"
if [ ! -r "$LOG_FILE" ] && [ -r "/var/log/nginx/${TEAM}.access.log" ]; then
    LOG_FILE="/var/log/nginx/${TEAM}.access.log"
fi

HOSTNAME=$(hostname 2>/dev/null || echo "ubuntu-server")
TIMESTAMP=$(date -u '+%Y-%m-%d %H:%M:%S UTC')

escape_html() {
    sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g'
}

# 3. Parse Nginx access log (excluding /live/ and self-refreshing status/report paths)
TOTAL_REQUESTS=0
UNIQUE_IPS=0
SUCCESS_2XX=0
NOT_FOUND_404=0
TOP_PAGES="No page requests recorded yet."
TOP_IPS="No visitor IPs recorded yet."
TOP_404S="No 404 Not Found errors recorded."

if [ -r "$LOG_FILE" ] && [ -s "$LOG_FILE" ]; then
    FILTERED_TMP=$(mktemp)
    trap 'rm -f "$FILTERED_TMP"' EXIT

    awk '
        NF >= 9 && $9 ~ /^[0-9][0-9][0-9]$/ {
            path = $7
            clean_path = path
            sub(/\?.*$/, "", clean_path)
            if (clean_path ~ /^\/live\// || clean_path == "/live" || clean_path == "/status.html" || clean_path == "/report.html") {
                next
            }
            print $1 "\t" clean_path "\t" $9
        }
    ' "$LOG_FILE" > "$FILTERED_TMP"

    TOTAL_REQUESTS=$(wc -l < "$FILTERED_TMP" | tr -d ' ')
    TOTAL_REQUESTS=${TOTAL_REQUESTS:-0}

    if [ "$TOTAL_REQUESTS" -gt 0 ]; then
        UNIQUE_IPS=$(cut -f1 "$FILTERED_TMP" | sort -u | wc -l | tr -d ' ')
        SUCCESS_2XX=$(awk -F'\t' '$3 ~ /^2/' "$FILTERED_TMP" | wc -l | tr -d ' ')
        NOT_FOUND_404=$(awk -F'\t' '$3 == "404"' "$FILTERED_TMP" | wc -l | tr -d ' ')

        RAW_PAGES=$(cut -f2 "$FILTERED_TMP" | sort | uniq -c | sort -rn | head -n 5 | awk '{printf "%6s  %s\n", $1, $2}')
        [ -n "$RAW_PAGES" ] && TOP_PAGES=$(printf '%s\n' "$RAW_PAGES" | escape_html)

        RAW_IPS=$(cut -f1 "$FILTERED_TMP" | sort | uniq -c | sort -rn | head -n 5 | awk '{printf "%6s  %s\n", $1, $2}')
        [ -n "$RAW_IPS" ] && TOP_IPS=$(printf '%s\n' "$RAW_IPS" | escape_html)

        RAW_404S=$(awk -F'\t' '$3 == "404" {print $2}' "$FILTERED_TMP" | sort | uniq -c | sort -rn | head -n 5 | awk '{printf "%6s  %s\n", $1, $2}')
        [ -n "$RAW_404S" ] && TOP_404S=$(printf '%s\n' "$RAW_404S" | escape_html)
    fi
fi

# 4. Generate report.html
cat <<EOF > "$REPORT_FILE"
<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <meta http-equiv="refresh" content="60">
    <title>Traffic Analytics — ShipIt Team Alpha</title>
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
            --emerald-border: #A7F3D0;
            --cobalt: #2563EB;
            --cobalt-soft: #EFF6FF;
            --amber: #D97706;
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

        /* Sticky Blurred Topbar */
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
            text-decoration: none;
        }

        .pulse-dot {
            width: 9px;
            height: 9px;
            border-radius: 9999px;
            background: var(--cobalt);
            box-shadow: 0 0 0 0 rgba(37, 99, 235, 0.4);
            animation: pulse 2.2s infinite;
        }

        @keyframes pulse {
            0% { box-shadow: 0 0 0 0 rgba(37, 99, 235, 0.4); }
            70% { box-shadow: 0 0 0 8px rgba(37, 99, 235, 0); }
            100% { box-shadow: 0 0 0 0 rgba(37, 99, 235, 0); }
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
            padding: 0.35rem 0.85rem;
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
            max-width: 600px;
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

        /* 4 KPI Bento Grid */
        .kpi-grid {
            display: grid;
            grid-template-columns: repeat(4, minmax(0, 1fr));
            gap: 1.25rem;
            margin-bottom: 2.75rem;
        }

        @media (max-width: 980px) {
            .kpi-grid { grid-template-columns: repeat(2, minmax(0, 1fr)); }
        }
        @media (max-width: 560px) {
            .kpi-grid { grid-template-columns: 1fr; }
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
            min-height: 158px;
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
            margin-bottom: 1.15rem;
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

        .kpi-number {
            font-family: 'Space Grotesk', sans-serif;
            font-size: 2.45rem;
            font-weight: 700;
            letter-spacing: -0.03em;
            line-height: 1.05;
            color: var(--text-primary);
            font-variant-numeric: tabular-nums;
        }

        .kpi-foot {
            margin-top: 0.9rem;
            font-size: 0.8rem;
            color: var(--text-secondary);
        }

        /* 3-Panel Analytics Grid */
        .ledger-grid {
            display: grid;
            grid-template-columns: repeat(2, minmax(0, 1fr));
            gap: 1.35rem;
        }

        @media (max-width: 860px) {
            .ledger-grid { grid-template-columns: 1fr; }
        }

        .ledger-full {
            grid-column: 1 / -1;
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
            padding: 0.95rem 1.4rem;
            display: flex;
            flex-wrap: wrap;
            justify-content: space-between;
            align-items: center;
            gap: 0.5rem;
        }

        .ledger-title {
            font-family: 'Space Grotesk', sans-serif;
            font-size: 1rem;
            font-weight: 700;
            color: var(--text-primary);
        }

        .ledger-tag {
            font-family: 'JetBrains Mono', monospace;
            font-size: 0.74rem;
            font-weight: 600;
            color: var(--text-muted);
        }

        .ledger-body {
            padding: 1.25rem 1.4rem;
            background: var(--surface);
        }

        .ledger-pre {
            font-family: 'JetBrains Mono', monospace;
            font-size: 0.86rem;
            line-height: 1.85;
            color: var(--text-primary);
            white-space: pre-wrap;
            word-break: break-word;
            overflow-x: auto;
        }

        /* Architectural Footer */
        .site-footer {
            border-top: 1px solid var(--border);
            background: rgba(255, 255, 255, 0.72);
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
            <a href="/" class="brand-lockup">
                <span class="pulse-dot"></span>
                <span>SHIPIT // TEAM ALPHA</span>
            </a>
            <div class="topbar-meta">
                <span class="pill mono">HOST: ${HOSTNAME}</span>
                <span class="pill mono">EXCLUDING /live/*</span>
                <span class="pill pill-live mono">5m CRON CADENCE</span>
            </div>
        </div>
    </nav>

    <main class="container">
        <section class="hero">
            <div>
                <div class="kicker mono">01 / LOG ANALYTICS &amp; TRAFFIC</div>
                <h1>Traffic Report</h1>
                <p class="hero-sub">
                    Aggregated Nginx access metrics from <span class="mono" style="color: var(--text-primary); font-weight: 600;">TEAM.access.log</span> (excluding self-reloading status endpoints).
                    Snapshot generated <span class="mono" style="color: var(--text-primary);">${TIMESTAMP}</span>.
                </p>
            </div>
            <div class="hero-actions">
                <a href="/" class="btn-pill btn-secondary">&larr; Back to Team Homepage</a>
                <a href="/live/status.html" class="btn-pill btn-primary">Server Telemetry &rarr;</a>
            </div>
        </section>

        <section class="kpi-grid">
            <article class="card">
                <div class="card-head">
                    <span class="card-label">Total Requests</span>
                    <span class="card-index">01</span>
                </div>
                <div class="kpi-number">${TOTAL_REQUESTS}</div>
                <div class="kpi-foot">Filtered site hits</div>
            </article>

            <article class="card">
                <div class="card-head">
                    <span class="card-label">Unique Visitors</span>
                    <span class="card-index">02</span>
                </div>
                <div class="kpi-number" style="color: var(--cobalt);">${UNIQUE_IPS}</div>
                <div class="kpi-foot">Distinct client IPs</div>
            </article>

            <article class="card">
                <div class="card-head">
                    <span class="card-label">Healthy (2xx)</span>
                    <span class="card-index">03</span>
                </div>
                <div class="kpi-number" style="color: var(--emerald);">${SUCCESS_2XX}</div>
                <div class="kpi-foot">Successful responses</div>
            </article>

            <article class="card">
                <div class="card-head">
                    <span class="card-label">Not Found (404)</span>
                    <span class="card-index">04</span>
                </div>
                <div class="kpi-number" style="color: var(--red);">${NOT_FOUND_404}</div>
                <div class="kpi-foot">Missing page probes</div>
            </article>
        </section>

        <section class="ledger-grid">
            <article class="ledger-card">
                <div class="ledger-toolbar">
                    <span class="ledger-title">Top 5 Pages</span>
                    <span class="ledger-tag">01 / HITS BY ROUTE</span>
                </div>
                <div class="ledger-body">
                    <pre class="ledger-pre">${TOP_PAGES}</pre>
                </div>
            </article>

            <article class="ledger-card">
                <div class="ledger-toolbar">
                    <span class="ledger-title">Top 5 Visitor IPs</span>
                    <span class="ledger-tag">02 / HITS BY CLIENT</span>
                </div>
                <div class="ledger-body">
                    <pre class="ledger-pre">${TOP_IPS}</pre>
                </div>
            </article>

            <article class="ledger-card ledger-full">
                <div class="ledger-toolbar">
                    <span class="ledger-title">Top 5 Missing Pages (404 Not Found)</span>
                    <span class="ledger-tag">03 / BROKEN ROUTES &amp; SCANNERS</span>
                </div>
                <div class="ledger-body">
                    <pre class="ledger-pre">${TOP_404S}</pre>
                </div>
            </article>
        </section>
    </main>

    <footer class="site-footer">
        <div class="footer-inner">
            <span><strong>ShipIt Team Alpha</strong> &mdash; Nginx Access Log Analytics (Task A12)</span>
            <span class="footer-team">Muhammad Junaid &bull; Maaz Ahmad &bull; Emaan Humayun &bull; Adnan Afridi</span>
        </div>
    </footer>
</body>
</html>
EOF

# Sync generated report.html to active Nginx serving paths if writable
for TARGET_PATH in \
    "/var/www/shipit-TEAM/site/report.html" \
    "/var/www/shipit-TEAM/live/report.html" \
    "/var/www/TEAM/live/report.html"; do
    TARGET_DIR=$(dirname "$TARGET_PATH")
    if [ -d "$TARGET_DIR" ] && [ "$REPORT_FILE" != "$TARGET_PATH" ]; then
        if [ -w "$TARGET_PATH" ] || ( [ ! -e "$TARGET_PATH" ] && [ -w "$TARGET_DIR" ] ); then
            cat "$REPORT_FILE" > "$TARGET_PATH" 2>/dev/null || true
        fi
    fi
done

echo "Traffic report written to: $REPORT_FILE"
