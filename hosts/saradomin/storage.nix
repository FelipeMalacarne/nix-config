{
  my.zfs = {
    # The first 8 hex characters of /etc/machine-id, which the reinstall
    # keeps, so the pools' recorded host ID stays saradomin's.
    hostId = "c9f0eb3c";
    # 3 GiB of the 16 GiB; the k3s pods need the rest.
    arcMax = 3 * 1024 * 1024 * 1024;
    # The pool on the 4 TB USB disk. Saradomin boots without it.
    extraPools = [ "media" ];
  };

  # Media containers use PUID/PGID 1001 and need to create library and
  # download entries in these hostPath directories. Keep the `e` rules
  # alongside `d`: `d` covers a fresh host, while `e` repairs ownership
  # and mode on directories that already existed before this config.
  systemd.tmpfiles.rules =
    let
      mediaPaths = [
        "/data"
        "/data/media"
        "/data/media/movies"
        "/data/media/tv"
        "/data/media/music"
        "/data/media/books"
        "/data/downloads"
        "/data/downloads/complete"
        "/data/downloads/incomplete"
      ];
    in
    map (path: "d ${path} 0775 1001 1001 -") mediaPaths
    ++ map (path: "e ${path} 0775 1001 1001 -") mediaPaths;
}
