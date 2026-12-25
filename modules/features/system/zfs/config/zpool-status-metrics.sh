# Writes $TEXTFILE from `zpool status`, replacing it in one rename so that
# node-exporter never reads a half-written file. A failure leaves the old one.
# JQ_PROGRAM is the filter that renders zpool-status.jq's metrics.

pools=$(zpool list -H -o name)
# shellcheck disable=SC2086 # one argument per pool; pool names hold no spaces
creation=$(zfs get -Hp -o name,value creation $pools | jq -Rn '[inputs | split("\t") | {(.[0]): (.[1] | tonumber)}] | add')

# The scrub end each pool exported last run: a running scrub or a resilver
# replaces the pool's one scan record, so the old end is the best answer left.
# A missing or corrupt file only means there is none.
previous=$(jq -Rn '[inputs | capture("^zpool_status_scrub_end_timestamp_seconds\\{pool=\"(?<pool>[^\"]*)\"\\} (?<end>[0-9]+)(\\.[0-9]+)?$")? | {(.pool): (.end | tonumber)}] | add // {}' "$TEXTFILE" 2>/dev/null) || previous='{}'

tmp=$(mktemp "$TEXTFILE.XXXXXX")
trap 'rm -f "$tmp"' EXIT
zpool status -j -p \
  | jq -r --argjson creation "$creation" --argjson previous "$previous" --argjson now "$(date +%s)" -f "$JQ_PROGRAM" >"$tmp"
chmod 0644 "$tmp"
mv "$tmp" "$TEXTFILE"
