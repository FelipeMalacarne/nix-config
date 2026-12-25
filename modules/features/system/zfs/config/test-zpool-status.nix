# Runs the zpool status exporter against zpool status -j -p captured on
# saradomin (zpool-status.json: two ONLINE pools, never scrubbed) and against
# that capture edited into a scrubbed pool with checksum errors, a permanent
# data error and a resilver on the other pool (zpool-status-scrubbed.json).
{ pkgs }:
pkgs.runCommand "zpool-status-textfile"
  {
    nativeBuildInputs = [
      pkgs.jq
      pkgs.prometheus.cli
    ];
  }
  ''
    program=${./zpool-status.jq}
    creation='{"media":1797305629,"rpool":1797340507}'

    render() {
      jq -r --argjson creation "$creation" --argjson previous "''${2:-{\}}" --argjson now 1797400000 -f "$program" "$1"
    }

    expect() {
      grep -qxF -- "$2" "$1" || {
        echo "missing from $1: $2" >&2
        cat "$1" >&2
        exit 1
      }
    }

    render ${./zpool-status.json} > never-scrubbed.prom
    render ${./zpool-status-scrubbed.json} > scrubbed.prom

    for file in never-scrubbed.prom scrubbed.prom; do
      promtool check metrics < "$file"
      for family in vdev_errors data_errors scrub_end_timestamp_seconds scrub_errors; do
        [ "$(grep -c "^# TYPE zpool_status_$family gauge$" "$file")" = 1 ]
      done
      expect "$file" 'zpool_status_collected_timestamp_seconds 1797400000'
      # One series per vdev and error type: a root and a leaf, three each, per pool.
      [ "$(grep -c '^zpool_status_vdev_errors{' "$file")" = 12 ]
    done

    # Never scrubbed: the pool's creation stands in for the scrub.
    expect never-scrubbed.prom 'zpool_status_scrub_end_timestamp_seconds{pool="rpool"} 1797340507'
    expect never-scrubbed.prom 'zpool_status_scrub_end_timestamp_seconds{pool="media"} 1797305629'
    expect never-scrubbed.prom 'zpool_status_scrub_errors{pool="rpool"} 0'
    expect never-scrubbed.prom 'zpool_status_data_errors{pool="rpool"} 0'
    expect never-scrubbed.prom 'zpool_status_vdev_errors{pool="rpool",vdev="rpool",type="checksum"} 0'
    expect never-scrubbed.prom 'zpool_status_vdev_errors{pool="rpool",vdev="wwn-0x5000000000000336-part3",type="checksum"} 0'
    expect never-scrubbed.prom 'zpool_status_vdev_errors{pool="media",vdev="usb-TOSHIBA_EXTERNAL_USB_20260811002432F-0:0",type="read"} 0'

    # Scrubbed with errors on an ONLINE pool: the case no other metric shows.
    expect scrubbed.prom 'zpool_status_scrub_end_timestamp_seconds{pool="rpool"} 1797003600'
    expect scrubbed.prom 'zpool_status_scrub_errors{pool="rpool"} 3'
    expect scrubbed.prom 'zpool_status_data_errors{pool="rpool"} 2'
    expect scrubbed.prom 'zpool_status_vdev_errors{pool="rpool",vdev="rpool",type="checksum"} 3'
    expect scrubbed.prom 'zpool_status_vdev_errors{pool="rpool",vdev="wwn-0x5000000000000336-part3",type="checksum"} 3'
    expect scrubbed.prom 'zpool_status_vdev_errors{pool="rpool",vdev="wwn-0x5000000000000336-part3",type="read"} 0'
    # A resilver is not a scrub: media falls back to its creation.
    expect scrubbed.prom 'zpool_status_scrub_end_timestamp_seconds{pool="media"} 1797305629'

    # A running scrub, and a resilver, keep the end the previous run exported.
    jq '(.pools.rpool.scan_stats) |= {function: "SCRUB", state: "SCANNING", start_time: "1797390000"}' \
      ${./zpool-status-scrubbed.json} > scanning.json
    previous='{"rpool":1797380000,"media":1797390000}'
    render scanning.json "$previous" > scanning.prom
    promtool check metrics < scanning.prom
    expect scanning.prom 'zpool_status_scrub_end_timestamp_seconds{pool="rpool"} 1797380000'
    expect scanning.prom 'zpool_status_scrub_end_timestamp_seconds{pool="media"} 1797390000'
    # No previous end: the creation stands in.
    render scanning.json > scanning-fresh.prom
    expect scanning-fresh.prom 'zpool_status_scrub_end_timestamp_seconds{pool="rpool"} 1797340507'

    # The service's script, with zpool and zfs stubbed, replaces the file in one
    # rename and leaves nothing behind.
    mkdir bin textfile
    cat > bin/zpool <<'STUB'
    #!/bin/sh
    case "$1" in
      list) printf 'media\nrpool\n' ;;
      status) cat ${./zpool-status-scrubbed.json} ;;
    esac
    STUB
    cat > bin/zfs <<'STUB'
    #!/bin/sh
    printf 'media\t1797305629\nrpool\t1797340507\n'
    STUB
    chmod +x bin/zpool bin/zfs
    export TEXTFILE="$PWD/textfile/zpool_status.prom" JQ_PROGRAM="$program"
    echo old > "$TEXTFILE"
    PATH="$PWD/bin:${pkgs.jq}/bin:${pkgs.coreutils}/bin" ${pkgs.bash}/bin/bash -euo pipefail ${./zpool-status-metrics.sh}
    promtool check metrics < "$TEXTFILE"
    expect "$TEXTFILE" 'zpool_status_scrub_errors{pool="rpool"} 3'
    [ "$(ls textfile)" = zpool_status.prom ]
    [ "$(stat -c %a "$TEXTFILE")" = 644 ]

    # A failing zpool leaves the previous file untouched.
    printf '#!/bin/sh\nexit 1\n' > bin/zpool
    cp "$TEXTFILE" before.prom
    if PATH="$PWD/bin:${pkgs.jq}/bin:${pkgs.coreutils}/bin" ${pkgs.bash}/bin/bash -euo pipefail ${./zpool-status-metrics.sh}; then
      echo "the script must fail when zpool does" >&2
      exit 1
    fi
    cmp before.prom "$TEXTFILE"
    [ "$(ls textfile)" = zpool_status.prom ]

    # The script reads the previous file: a running scrub keeps its end, and a
    # corrupt file falls back to the creation without failing the run.
    cat > bin/zpool <<'STUB'
    #!/bin/sh
    case "$1" in
      list) printf 'media\nrpool\n' ;;
      status) cat scanning.json ;;
    esac
    STUB
    cp "$TEXTFILE" before.prom
    sed -i 's/^zpool_status_scrub_end_timestamp_seconds{pool="rpool"} .*/zpool_status_scrub_end_timestamp_seconds{pool="rpool"} 1797380000/' "$TEXTFILE"
    PATH="$PWD/bin:${pkgs.jq}/bin:${pkgs.coreutils}/bin" ${pkgs.bash}/bin/bash -euo pipefail ${./zpool-status-metrics.sh}
    expect "$TEXTFILE" 'zpool_status_scrub_end_timestamp_seconds{pool="rpool"} 1797380000'
    printf '\377garbage{{\n' > "$TEXTFILE"
    PATH="$PWD/bin:${pkgs.jq}/bin:${pkgs.coreutils}/bin" ${pkgs.bash}/bin/bash -euo pipefail ${./zpool-status-metrics.sh}
    expect "$TEXTFILE" 'zpool_status_scrub_end_timestamp_seconds{pool="rpool"} 1797340507'

    touch $out
  ''
