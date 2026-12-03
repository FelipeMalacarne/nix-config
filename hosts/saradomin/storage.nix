{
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
