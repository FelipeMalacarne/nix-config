{
  my.zfs = {
    # The first 8 hex characters of /etc/machine-id, which the reinstall
    # keeps, so the pools' recorded host ID stays saradomin's.
    hostId = "c9f0eb3c";
    # 3 GiB of the 16 GiB; the k3s pods need most of the rest.
    arcMax = 3 * 1024 * 1024 * 1024;
    # The pool on the 4 TB USB disk. Saradomin boots without it.
    extraPools = [ "media" ];
  };

  # Every volume lives in an OpenEBS ZFS class, on rpool/k8s or the media
  # pool, so the local-path provisioner has nothing left to serve.
  my.k3s.disable = [ "local-storage" ];

  # Less than the ARC may take, which ZFS gives back under memory pressure:
  # the 15.4 GiB the node reports must still fit the pods' requests and a job
  # of the Actions runner (2.5 GiB with dind), with at least 512 MiB to spare.
  my.k3s.systemReservedMemory = 2 * 1024 * 1024 * 1024;
}
