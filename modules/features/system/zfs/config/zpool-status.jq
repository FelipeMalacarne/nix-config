# Renders `zpool status -j -p` as Prometheus text exposition.
# --argjson creation  {"<pool>": <unix time its root dataset was created>}
# --argjson now       unix time of the run
# Under -p every number is a decimal string, and times are unix seconds.

def esc: gsub("\\\\"; "\\\\") | gsub("\""; "\\\"") | gsub("\n"; "\\n");

def family($name; $help; samples):
  "# HELP \($name) \($help)",
  "# TYPE \($name) gauge",
  ([samples][]);

# A vdev and every vdev below it.
def vdevs: recurse(.vdevs // {} | to_entries[] | .value);

# The last scrub that ran to its end. The pool keeps one scan record, so a
# resilver, a running scrub or a cancelled one hides it: those fall back to the
# pool's creation, which only makes the scrub look older than it is.
def finished_scrub:
  .scan_stats
  | select(. != null and .function == "SCRUB" and .state == "FINISHED");

[.pools[]] as $pools
| family(
    "zpool_status_vdev_errors";
    "Read, write and checksum errors of a vdev, the pool's root vdev included.";
    $pools[] | .name as $pool | .vdevs[] | vdevs | . as $vdev
    | ["read", "write", "checksum"][] as $type
    | "zpool_status_vdev_errors{pool=\"\($pool | esc)\",vdev=\"\($vdev.name | esc)\",type=\"\($type)\"} \($vdev["\($type)_errors"] // "0" | tonumber)"
  ),
  family(
    "zpool_status_data_errors";
    "Permanent data errors of the pool.";
    $pools[] | "zpool_status_data_errors{pool=\"\(.name | esc)\"} \(.error_count // "0" | tonumber)"
  ),
  family(
    "zpool_status_scrub_end_timestamp_seconds";
    "Unix time the last completed scrub ended, or the pool's creation if it never completed one.";
    $pools[] | "zpool_status_scrub_end_timestamp_seconds{pool=\"\(.name | esc)\"} \(finished_scrub.end_time // $creation[.name] | tonumber)"
  ),
  family(
    "zpool_status_scrub_errors";
    "Errors the last completed scrub found, 0 if none completed.";
    $pools[] | "zpool_status_scrub_errors{pool=\"\(.name | esc)\"} \(finished_scrub.errors // "0" | tonumber)"
  ),
  family(
    "zpool_status_collected_timestamp_seconds";
    "Unix time this file was written.";
    "zpool_status_collected_timestamp_seconds \($now)"
  )
